const { spawn } = require("node:child_process");
const { once } = require("node:events");
const { ChunkEncoder, PRESETS } = require("./codec");
const { SoundEncoder, RATE } = require("./sound");

// its own process, so it gets its own cpu core and Pixel.js can tell the computer that its not important
// when it had normal priority the movie lagged like crazy while it was still converting
let config, videoPath, tile;

// biggest a tile gets for one second. when the camera moves every single pixel changes and its suddenly
// 5 times the data, thats what made it stutter. u cant see the lost detail anyway when everything moves
const MAX_BYTES = 2 * 1024 * 1024;

async function readFfmpeg(args, onPiece) {
    const proc = spawn(config.ffmpeg, [
        "-v", "error", "-nostdin", "-i", videoPath,
        ...(config.maxSeconds ? ["-t", String(config.maxSeconds)] : []),
        ...args, "pipe:1",
    ], { stdio: ["ignore", "pipe", "inherit"] });
    const exit = once(proc, "close");
    exit.catch(() => {}); // handled below, this just stops node yelling if it fails early
    for await (const piece of proc.stdout) await onPiece(piece);
    const [code] = await exit;
    if (code !== 0) throw new Error(`ffmpeg stopped with code ${code}`);
}

// waits till its really saved, else a slow disk or database means it all piles up in memory
async function save(chunk) {
    const saved = once(process, "message");
    process.send({ chunk });
    await saved;
}

async function encodeTile() {
    const { width, height, fps, quality } = config;
    const filters = [
        `fps=${fps}`,
        // black bars instead of stretching if its not the same shape
        `scale=${width}:${height}:force_original_aspect_ratio=decrease:flags=lanczos:out_color_matrix=bt601:out_range=full`,
        `pad=${width}:${height}:(ow-iw)/2:(oh-ih)/2`,
        `crop=${tile.width}:${tile.height}:${tile.x}:${tile.y}`,
        "format=yuv420p",
    ].join(",");

    // best one first, then the ones to fall back on
    const names = Object.keys(PRESETS);
    const encoders = names.slice(0, names.indexOf(quality) + 1).reverse()
        .map((name) => new ChunkEncoder({ width: tile.width, height: tile.height, quality: name, chunkFrames: fps }));
    const { frameSize } = encoders[0];
    const second = Buffer.alloc(frameSize * fps); // kept around in case it has to go again
    const encodeSecond = (count) => {
        let chunk;
        for (const encoder of encoders) {
            for (let i = 0; i < count; i++) encoder.add(second.subarray(i * frameSize, (i + 1) * frameSize));
            chunk = encoder.flushPieces();
            if (chunk.length <= MAX_BYTES) break;
        }
        return chunk;
    };
    let filled = 0;
    let frames = 0;
    await readFfmpeg(["-map", "0:v:0", "-vf", filters, "-f", "rawvideo"], async (piece) => {
        // pipe pieces dont line up with frames at all so glue them back together
        for (let offset = 0; offset < piece.length;) {
            const copied = piece.copy(second, filled, offset);
            offset += copied;
            filled += copied;
            if (filled < second.length) break;
            filled = 0;
            frames += fps;
            await save(encodeSecond(fps));
        }
    });
    const left = Math.floor(filled / frameSize);
    if (left > 0) await save(encodeSecond(left));
    frames += left;
    if (frames === 0) throw new Error("ffmpeg didnt give any frames back");
    return frames;
}

async function encodeSound() {
    const encoder = new SoundEncoder();
    let rest = Buffer.alloc(0);
    // some files start their sound a bit late, first_pts fills that up with silence so it stays in sync
    await readFfmpeg([
        "-map", "0:a:0", "-af", "aresample=async=1:first_pts=0", "-ac", "2", "-ar", String(RATE), "-f", "f32le",
    ], async (piece) => {
        const bytes = Buffer.concat([rest, piece]);
        const whole = bytes.length - (bytes.length % 8); // left and right, 4 bytes each
        rest = bytes.subarray(whole);
        // copied cause a Float32Array has to start on a multiple of 4 and node doesnt promise that
        const samples = new Float32Array(new Uint8Array(bytes.subarray(0, whole)).buffer);
        for (const chunk of encoder.add(samples)) await save(chunk);
    });
    for (const chunk of encoder.finish()) await save(chunk);
}

process.once("disconnect", () => process.exit()); // the server got closed, no point finishing
process.once("message", async (job) => {
    ({ config, videoPath, tile } = job);
    const frames = await (tile ? encodeTile() : encodeSound());
    process.send({ done: true, frames }, () => process.exit());
});
