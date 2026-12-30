const path = require("node:path");
const { PRESETS } = require("./codec");

const env = process.env;

function int(name, fallback) {
    const value = env[name] ? Number(env[name]) : fallback;
    if (!Number.isInteger(value) || value < 0) throw new Error(`${name} has to be a whole number, got "${env[name]}"`);
    return value;
}

const config = {
    // npm start -- some/folder wins over the .env
    moviesDir: path.resolve(process.argv[2] || env.MOVIES_DIR || path.join(__dirname, "../../movies")),
    width: int("WIDTH", 1280),
    height: int("HEIGHT", 720),
    fps: int("FPS", 30),
    quality: env.QUALITY || "high",
    maxSeconds: int("MAX_SECONDS", 0), // 0 = the whole thing
    port: int("PORT", 8080),
    host: env.HOST || "127.0.0.1", // only ur own pc can reach it unless u change this
    ffmpeg: env.FFMPEG_PATH || "ffmpeg",
    ffprobe: env.FFPROBE_PATH || "ffprobe",
    cacheDir: path.resolve(__dirname, "../cache"),
    // disk even if theres a mongo uri, good for videos that wont fit in a free cluster
    mongoUri: env.STORAGE === "disk" ? "" : env.MONGODB_URI || "",
    mongoDb: env.MONGODB_DB || "pixelstream",
};

// colour is stored at half size so odd numbers dont work
// an EditableImage stops at 1024 and we use up to 2 of them each way, so 2048 is the most
for (const side of ["width", "height"]) {
    if (config[side] < 2 || config[side] % 2 || config[side] > 2048) {
        throw new Error(`${side} has to be an even number up to 2048, got ${config[side]}`);
    }
}
if (config.fps < 1 || config.fps > 60) throw new Error(`FPS has to be 1 to 60, got ${config.fps}`);
if (env.STORAGE && !["disk", "mongodb"].includes(env.STORAGE)) throw new Error("STORAGE has to be disk or mongodb");
if (env.STORAGE === "mongodb" && !config.mongoUri) throw new Error("STORAGE is mongodb but MONGODB_URI is empty");
if (!PRESETS[config.quality]) throw new Error(`QUALITY has to be one of: ${Object.keys(PRESETS).join(", ")}`);

module.exports = config;
