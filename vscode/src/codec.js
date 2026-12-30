const { zstdCompressSync, constants } = require("node:zlib");

// bump this if the byte layout changes, old cached chunks get ignored then
const VERSION = 4;

// how a chunk looks once its unzipped (for videos its cut into a few zips, see flushPieces):
//   frame after frame, each one is a Y plane (w*h) then U then V (w/2 * h/2 each)
//   every byte is a difference, not a colour
//   first frame of a chunk: difference from the pixel on its left (top one for the first column)
//   all the other frames: difference from the same pixel one frame ago
// most of a video barely changes frame to frame so its mostly zeros, and zstd eats zeros

const PIECE_FRAMES = 5;

// our eyes are way worse at colour than brightness so colour gets rounded harder
const PRESETS = {
    low: { luma: { step: 8, ignore: 9 }, chroma: { step: 10, ignore: 9 } },
    medium: { luma: { step: 6, ignore: 6 }, chroma: { step: 8, ignore: 7 } },
    high: { luma: { step: 3, ignore: 3 }, chroma: { step: 4, ignore: 4 } },
};

function encodePlane(cur, recon, out, start, width, height, { step, ignore }, isKey) {
    for (let y = 0; y < height; y++) {
        for (let x = 0; x < width; x++) {
            const i = start + y * width + x;
            let pred;
            if (!isKey) pred = recon[i];
            else if (x > 0) pred = recon[i - 1];
            else if (y > 0) pred = recon[i - width];
            else pred = 128;

            const diff = cur[i] - pred;
            if (!isKey && diff <= ignore && diff >= -ignore) {
                out[i] = 0;
                continue;
            }

            // gotta predict from what the player will actually have, not the real frame
            // otherwise the rounding errors pile up and the picture slowly melts
            let value = pred + Math.round(diff / step) * step;
            if (value < 0) value = 0;
            else if (value > 255) value = 255;
            out[i] = (value - pred) & 255;
            recon[i] = value;
        }
    }
}

function zip(data) {
    // roblox refuses to unzip if the original size isnt in the header, thats what pledgedSrcSize is for
    return zstdCompressSync(data, {
        pledgedSrcSize: data.length,
        params: { [constants.ZSTD_c_compressionLevel]: 9 },
    });
}

class ChunkEncoder {
    constructor({ width, height, chunkFrames, quality }) {
        this.width = width;
        this.height = height;
        this.chunkFrames = chunkFrames;
        this.preset = PRESETS[quality];
        this.frameSize = (width * height * 3) / 2;
        this.recon = new Uint8Array(this.frameSize);
        this.raw = new Uint8Array(this.frameSize * chunkFrames);
        this.count = 0;
    }

    add(frame) {
        const { width, height, preset, recon } = this;
        const out = this.raw.subarray(this.count * this.frameSize, (this.count + 1) * this.frameSize);
        const isKey = this.count === 0;
        const lumaSize = width * height;
        encodePlane(frame, recon, out, 0, width, height, preset.luma, isKey);
        encodePlane(frame, recon, out, lumaSize, width / 2, height / 2, preset.chroma, isKey);
        encodePlane(frame, recon, out, lumaSize * 1.25, width / 2, height / 2, preset.chroma, isKey);
        this.count++;
    }

    // everything in one zip, thats what the artwork uses
    flush() {
        const data = this.raw.subarray(0, this.count * this.frameSize);
        this.count = 0;
        return zip(data);
    }

    // unzipping a whole second of 1080p in one go made roblox skip a frame, so its a few small zips now
    // the size of every zip (u32) comes first, then the zips
    flushPieces() {
        const { raw, frameSize, chunkFrames, count } = this;
        const sizes = Buffer.alloc(Math.ceil(chunkFrames / PIECE_FRAMES) * 4);
        const pieces = [];
        for (let start = 0; start < count; start += PIECE_FRAMES) {
            const end = Math.min(start + PIECE_FRAMES, count);
            const piece = zip(raw.subarray(start * frameSize, end * frameSize));
            sizes.writeUInt32LE(piece.length, pieces.length * 4);
            pieces.push(piece);
        }
        this.count = 0;
        return Buffer.concat([sizes, ...pieces]);
    }
}

module.exports = { ChunkEncoder, zip, PRESETS, PIECE_FRAMES, VERSION };
