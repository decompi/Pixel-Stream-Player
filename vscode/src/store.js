const fs = require("node:fs/promises");
const path = require("node:path");

// both of these do the same things, the rest of the code doesnt care which one its using
// open(id) is one video (or its artwork), list() is every finished video thats saved

function diskStore(root) {
    const open = async (id) => {
        const dir = path.join(root, id);
        await fs.mkdir(dir, { recursive: true });
        const read = (name) => fs.readFile(path.join(dir, name)).catch((err) => {
            if (err.code === "ENOENT") return null;
            throw err;
        });
        return {
            async getInfo() {
                const raw = await read("info.json");
                return raw && JSON.parse(raw);
            },
            putInfo: (info) => fs.writeFile(path.join(dir, "info.json"), JSON.stringify(info)),
            getChunk: (index) => read(`${index}.bin`),
            putChunk: (index, data) => fs.writeFile(path.join(dir, `${index}.bin`), data),
        };
    };
    return {
        name: "disk",
        open,
        async list() {
            const ids = await fs.readdir(root).catch(() => []);
            const found = [];
            for (const id of ids) {
                const raw = await fs.readFile(path.join(root, id, "info.json")).catch(() => null);
                const info = raw && JSON.parse(raw);
                if (info?.movie) found.push({ id, info });
            }
            return found;
        },
    };
}

async function mongoStore(uri, dbName) {
    const { MongoClient } = require("mongodb");
    const client = new MongoClient(uri, { serverSelectionTimeoutMS: 10_000 });
    await client.connect();
    const db = client.db(dbName);
    const videos = db.collection("videos");
    const chunks = db.collection("chunks");
    return {
        name: "mongodb",
        open: async (id) => ({
            getInfo: () => videos.findOne({ _id: id }, { projection: { _id: 0 } }),
            putInfo: (info) => videos.replaceOne({ _id: id }, info, { upsert: true }),
            async getChunk(index) {
                const doc = await chunks.findOne({ _id: `${id}:${index}` });
                return doc && Buffer.from(doc.data.buffer);
            },
            putChunk: (index, data) => chunks.replaceOne({ _id: `${id}:${index}` }, { data }, { upsert: true }),
        }),
        async list() {
            const docs = await videos.find({ movie: { $exists: true } }).toArray();
            return docs.map(({ _id, ...info }) => ({ id: _id, info }));
        },
    };
}

module.exports = async (config) =>
    config.mongoUri ? mongoStore(config.mongoUri, config.mongoDb) : diskStore(config.cacheDir);
