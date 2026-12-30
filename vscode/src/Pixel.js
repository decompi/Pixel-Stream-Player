const { execFile, fork } = require("node:child_process");
const { promisify } = require("node:util");
const { setTimeout: sleep } = require("node:timers/promises");
const fs = require("node:fs/promises");
const os = require("node:os");
const path = require("node:path");
const { PIECE_FRAMES, VERSION } = require("./codec");

const run = promisify(execFile);

// big pictures get cut into 4 tiles, roblox draws each one on its own cpu core
// one core taps out around 540p, 4 of them can do 1080p
function cutTiles(width, height) {
    const cut = (size, limit) => {
        const half = Math.round(size / 4) * 2; // has to be even cause of the half size colour
        return size > limit ? [[0, half], [half, size - half]] : [[0, size]];
    };
    return cut(height, 360).flatMap(([y, h]) => cut(width, 640).map(([x, w]) => ({ x, y, width: w, height: h })));
}

// one movie, encoded with the current settings
class Pixel {
    constructor(config, movie, store) {
        this.config = config;
        this.movie = movie;
        this.root = store;
        this.info = null;
        this.ready = { sound: 0 }; // how many chunks of every tile can be served right now
        this.done = false;
        this.error = null;
    }

    static suffix({ width, height, fps, quality, maxSeconds }) {
        return `_${width}x${height}_${fps}fps_${quality}_${maxSeconds || "full"}_v${VERSION}`;
    }

    // opened is done once we know the size and length, the encoding keeps going after that
    start() {
        this.opened = this.open();
        this.opened.then(async (state) => {
            const { title } = this.movie;
            if (state === "cached") return console.log(`${title}: already encoded`);
            console.log(`${title}: encoding`);
            const start = Date.now();
            const { frames, bytes } = await this.encode();
            const kbPerSecond = bytes / 1024 / (frames / this.config.fps);
            console.log(
                `${title}: done in ${((Date.now() - start) / 1000).toFixed(1)}s, ` +
                `${(bytes / 1024 / 1024).toFixed(1)} MB, ${kbPerSecond.toFixed(0)} KB per second of video`
            );
        }).catch((err) => {
            this.error = err;
            console.error(`${this.movie.title}: ${err.message}`);
        });
    }

    async open() {
        const { movie, config } = this;
        const { key, title, year, description, genre } = movie;
        const about = { key, title, year, description, genre };
        const file = movie.videoPath && await fs.stat(movie.videoPath);
        this.store = await this.root.open(key + Pixel.suffix(config));

        const saved = await this.store.getInfo();
        // the size check catches u swapping the video but keeping the same filename
        if (saved && (!file || saved.fileSize === file.size)) {
            // the title and stuff is saved too, thats all a server without the files has to go on
            if (file && JSON.stringify(saved.movie) !== JSON.stringify(about)) {
                saved.movie = about;
                await this.store.putInfo(saved);
            }
            this.info = saved;
            this.ready = { sound: saved.soundChunks };
            saved.tiles.forEach((_, index) => { this.ready[index] = saved.chunks; });
            this.done = true;
            return "cached";
        }
        if (!file) throw new Error("its not in the database");

        this.info = {
            width: config.width,
            height: config.height,
            fps: config.fps,
            chunkFrames: config.fps, // 1 second each
            pieceFrames: PIECE_FRAMES,
            tiles: cutTiles(config.width, config.height),
            sound: await this.hasSound(),
            frames: Math.floor(movie.seconds * config.fps),
            chunks: Math.ceil(movie.seconds),
            fileSize: file.size,
            movie: about,
        };
        this.info.tiles.forEach((_, index) => { this.ready[index] = 0; });
        return "encoding";
    }

    async hasSound() {
        const { stdout } = await run(this.config.ffprobe, [
            "-v", "error", "-select_streams", "a:0", "-show_entries", "stream=index", "-of", "csv=p=0", this.movie.videoPath,
        ]);
        return stdout.trim() !== "";
    }

    // one worker per tile plus one for the sound, all at the same time
    async encode() {
        const { info, store } = this;
        const { videoPath } = this.movie;
        // the mongo password doesnt need to go anywhere else
        const { ffmpeg, width, height, fps, quality, maxSeconds } = this.config;
        const config = { ffmpeg, width, height, fps, quality, maxSeconds };
        let bytes = 0;

        const workers = [];
        const run = (part, tile) => new Promise((resolve, reject) => {
            // advanced so the chunks go over as bytes and not as giant json
            const worker = fork(path.join(__dirname, "worker.js"), {
                serialization: "advanced",
                execArgv: [], // else it reads the .env again
                env: { ...process.env, MONGODB_URI: "" },
            });
            workers.push(worker);
            // only use whatever cpu is left over, somebody is probably watching while this runs
            os.setPriority(worker.pid, os.constants.priority.PRIORITY_LOW);
            worker.send({ config, videoPath, tile });
            worker.on("error", reject);
            worker.on("exit", () => reject(new Error("a worker stopped early"))); // does nothing if its already done
            worker.on("message", async ({ chunk, done, frames }) => {
                if (done) return resolve(frames);
                try {
                    await store.putChunk(`${part}_${this.ready[part]}`, Buffer.from(chunk));
                    bytes += chunk.length;
                    this.ready[part]++;
                    worker.send("saved");
                } catch (err) {
                    reject(err);
                }
            });
        });

        try {
            const jobs = info.tiles.map((tile, index) => run(index, tile));
            if (info.sound) jobs.push(run("sound"));
            // the length from ffprobe is only a guess, now we know the real one
            [info.frames] = await Promise.all(jobs);
        } catch (err) {
            for (const worker of workers) worker.kill();
            this.error = err;
            throw err;
        }
        info.chunks = this.ready[0];
        info.soundChunks = this.ready.sound;
        // info goes in last, so if u kill it halfway it wont look finished next time
        await store.putInfo(info);
        this.done = true;
        return { frames: info.frames, bytes };
    }

    // null = theres no such chunk, undefined = not encoded yet, try again
    async getPart(part, index) {
        const deadline = Date.now() + 3000;
        while (index >= this.ready[part]) {
            if (this.error) throw this.error;
            if (this.done) return null;
            if (index >= this.info.chunks + 1) return null;
            if (Date.now() > deadline) return undefined;
            await sleep(50);
        }
        return this.store.getChunk(`${part}_${index}`);
    }

    // every tile and the sound in one go. roblox only lets a server do 500 requests a minute, and
    // asking for all 5 parts separately hit that after skipping around a few times
    // its how many parts, the size of each one (all u32), then the parts. the sound is last, empty if theres none
    async getSecond(index) {
        const names = this.info.tiles.map((_, tile) => tile);
        const parts = await Promise.all(names.map((name) => this.getPart(name, index)));
        // the sound can be a tiny bit shorter than the picture, thats fine
        const sound = this.info.sound ? await this.getPart("sound", index) : null;
        if (parts.includes(null)) return null;
        if (parts.includes(undefined) || sound === undefined) return undefined;
        parts.push(sound ?? Buffer.alloc(0));
        const sizes = Uint32Array.from([parts.length, ...parts.map((part) => part.length)]);
        return Buffer.concat([Buffer.from(sizes.buffer), ...parts]);
    }
}

module.exports = Pixel;
