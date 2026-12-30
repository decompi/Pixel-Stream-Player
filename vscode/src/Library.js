const { execFile } = require("node:child_process");
const { promisify } = require("node:util");
const { createHash } = require("node:crypto");
const fs = require("node:fs/promises");
const path = require("node:path");
const { ChunkEncoder } = require("./codec");
const Pixel = require("./Pixel");

const run = promisify(execFile);

const VIDEOS = [".mp4", ".mkv", ".mov", ".webm", ".avi", ".m4v"];
const PICTURES = [".jpg", ".jpeg", ".png", ".webp"];
const RESCAN_MS = 5000;

// card is the lil one in the rows, hero is the big one behind the title
// 1024 is as big as an EditableImage goes
const ART = { card: [384, 216], hero: [1024, 576] };

// "The.Matrix.1999.1080p.BluRay" -> The Matrix, 1999
function readFilename(name) {
    const words = name.replace(/[._]+/g, " ").trim();
    const match = /^(.+?)[\s([]+((?:19|20)\d\d)\b/.exec(words);
    if (match) return { title: match[1].trim(), year: Number(match[2]) };
    return { title: words.replace(/\s+(?:\d{3,4}p|4k|bluray|webrip|x26[45])\b.*$/i, "") };
}

class Library {
    constructor(config, store) {
        this.config = config;
        this.store = store;
        this.movies = new Map();
        this.scannedAt = 0;
        this.scanning = null;
        this.skipped = new Set(); // so it only complains about a broken file once
    }

    // looks at the folder again every few seconds, so u can drop a movie in without restarting
    async list() {
        if (!this.scanning && Date.now() - this.scannedAt > RESCAN_MS) {
            this.scanning = this.scan().finally(() => {
                this.scannedAt = Date.now();
                this.scanning = null;
            });
        }
        await this.scanning;
        return [...this.movies.values()];
    }

    async get(id) {
        if (!this.movies.has(id)) await this.list();
        return this.movies.get(id);
    }

    async scan() {
        const { moviesDir } = this.config;
        const files = await fs.readdir(moviesDir, { recursive: true }).catch(() => []);
        const found = new Map();
        for (const file of files.sort()) {
            const parts = path.parse(file);
            if (parts.name.startsWith(".") || !VIDEOS.includes(parts.ext.toLowerCase())) continue;
            const id = createHash("sha1").update(file).digest("hex").slice(0, 12);
            const base = path.join(parts.dir, parts.name);
            try {
                found.set(id, await this.read(id, file, base, files));
            } catch (err) {
                // one broken file shouldnt take the whole menu down
                if (!this.skipped.has(file)) console.error(`skipping ${file}, couldnt read it: ${err.message.split("\n")[0]}`);
                this.skipped.add(file);
            }
        }

        // no files at all means this is probably a hosted server that only has the database
        if (found.size === 0) {
            const suffix = Pixel.suffix(this.config);
            for (const { id: savedId, info } of await this.store.list()) {
                if (!savedId.endsWith(suffix)) continue;
                const id = createHash("sha1").update(info.movie.key).digest("hex").slice(0, 12);
                const seconds = info.frames / info.fps;
                found.set(id, this.movies.get(id) ?? { ...info.movie, id, seconds, addedAt: 0 });
            }
        }
        this.movies = found;
    }

    async read(id, file, base, files) {
        const { moviesDir, ffprobe, maxSeconds } = this.config;
        const videoPath = path.join(moviesDir, file);
        const picture = files.find((other) => PICTURES.some((ext) => other.toLowerCase() === (base + ext).toLowerCase()));
        const stamps = [];
        for (const part of [file, picture, `${base}.json`]) {
            const stat = part && await fs.stat(path.join(moviesDir, part)).catch(() => null);
            stamps.push(stat ? `${stat.size}:${stat.mtimeMs}` : "");
        }
        const signature = stamps.join("|");
        const old = this.movies.get(id);
        if (old?.signature === signature) return old;

        const { stdout } = await run(ffprobe, [
            "-v", "error", "-show_entries", "format=duration:format_tags", "-of", "json", videoPath,
        ]);
        const format = JSON.parse(stdout).format ?? {};
        const seconds = parseFloat(format.duration);
        if (!(seconds > 0)) throw new Error("ffprobe couldnt read how long it is");

        // Name.json next to the video wins, then the folder its in, then whatever the file says
        const raw = await fs.readFile(path.join(moviesDir, `${base}.json`), "utf8").catch(() => "{}");
        const extra = JSON.parse(raw);
        const tags = format.tags ?? {};
        const guess = readFilename(path.basename(base));
        const folder = path.dirname(file);
        return {
            id,
            // top level files keep the same key they had before there was a library, so old caches still work
            key: file.replace(/[^\w.-]/g, "_"),
            title: String(extra.title ?? tags.title ?? guess.title),
            year: Number(extra.year ?? guess.year) || null,
            description: String(extra.description ?? ""),
            genre: String(extra.genre ?? (folder === "." ? tags.genre : path.basename(folder)) ?? "Movies"),
            seconds: maxSeconds ? Math.min(seconds, maxSeconds) : seconds,
            addedAt: (await fs.stat(videoPath)).birthtimeMs,
            videoPath,
            picturePath: picture && path.join(moviesDir, picture),
            signature,
        };
    }

    // only starts encoding once somebody hits play, a whole folder would fill the disk pretty fast
    async play(movie) {
        if (movie.pixel?.error) movie.pixel = null; // failed last time, give it another go
        if (!movie.pixel) {
            movie.pixel = new Pixel(this.config, movie, this.store);
            movie.pixel.start();
        }
        await movie.pixel.opened;
        return movie.pixel;
    }

    art(movie, size) {
        movie.art ??= {};
        movie.art[size] ??= this.makeArt(movie, size).catch((err) => {
            movie.art[size] = null;
            throw err;
        });
        return movie.art[size];
    }

    // same format as a video thats only 1 frame long, so roblox can reuse the decoder
    async makeArt(movie, size) {
        const [width, height] = ART[size];
        const store = await this.store.open(`${movie.key}_art_${size}`);
        const saved = await store.getInfo();
        if (saved && (!movie.videoPath || saved.signature === movie.signature)) return store.getChunk(0);
        if (!movie.videoPath) return null;

        // no picture? grab a frame a bit into the movie, the very start is usually just black
        const source = movie.picturePath
            ? ["-i", movie.picturePath]
            : ["-ss", String(movie.seconds * 0.1), "-i", movie.videoPath];
        const { stdout } = await run(this.config.ffmpeg, [
            "-v", "error", "-nostdin", ...source, "-map", "0:v:0", "-frames:v", "1", "-vf", [
                // looks at 100 frames and picks the most normal looking one, so it doesnt land on a blur or a fade
                ...(movie.picturePath ? [] : ["thumbnail=100"]),
                `scale=${width}:${height}:force_original_aspect_ratio=increase:flags=lanczos:out_color_matrix=bt601:out_range=full`,
                `crop=${width}:${height}`,
                "format=yuv420p",
            ].join(","), "-f", "rawvideo", "pipe:1",
        ], { encoding: "buffer", maxBuffer: 8 * 1024 * 1024 });

        const encoder = new ChunkEncoder({ width, height, quality: "high", chunkFrames: 1 });
        if (stdout.length !== encoder.frameSize) throw new Error(`couldnt get a picture out of ${movie.title}`);
        encoder.add(stdout);
        const chunk = encoder.flush();
        await store.putChunk(0, chunk);
        await store.putInfo({ signature: movie.signature });
        return chunk;
    }
}

module.exports = { Library, ART };
