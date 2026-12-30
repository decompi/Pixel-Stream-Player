const http = require("node:http");
const config = require("./config");
const openStore = require("./store");
const { Library, ART } = require("./Library");

let library;

const json = (res, value) => {
    res.setHeader("content-type", "application/json");
    res.end(JSON.stringify(value));
};
const fail = (res, code, message) => {
    res.statusCode = code;
    res.end(message);
};

// GET /library                all the movies
// GET /movie/ID/art/card      picture for the menu, card or hero
// GET /movie/ID/info          size, fps, how many chunks. this is what starts the encoding
// GET /movie/ID/second/0      one second of the movie, all the tiles and the sound
async function handle(req, res) {
    if (req.url === "/library") {
        const movies = await library.list();
        return json(res, movies.map(({ id, title, year, description, genre, seconds, addedAt }) => (
            { id, title, year, description, genre, seconds, addedAt }
        )));
    }

    const match = /^\/movie\/([0-9a-f]{12})\/(info|art\/\w+|second\/\d{1,7})$/.exec(req.url);
    const movie = match && await library.get(match[1]);
    if (!movie) return fail(res, 404, "not found");
    const [what, value] = match[2].split("/");

    if (what === "info") {
        const { width, height, fps, chunkFrames, pieceFrames, frames, chunks, tiles, sound } = (await library.play(movie)).info;
        return json(res, { width, height, fps, chunkFrames, pieceFrames, frames, chunks, tiles, sound });
    }

    let data;
    if (what === "art") data = Object.hasOwn(ART, value) ? await library.art(movie, value) : null;
    else data = await (await library.play(movie)).getSecond(Number(value));
    if (data === null) return fail(res, 404, "not found");
    if (data === undefined) return fail(res, 503, "still encoding that part");
    res.setHeader("content-type", "application/octet-stream");
    res.end(data);
}

async function main() {
    const store = await openStore(config);
    library = new Library(config, store);
    const movies = await library.list();

    const server = http.createServer((req, res) => {
        handle(req, res).catch((err) => {
            console.error(err.message);
            fail(res, 500, "server error");
        });
    });
    server.on("error", (err) => {
        const hint = err.code === "EADDRINUSE" ? " its probably already running in another terminal" : "";
        console.error(`couldnt start on port ${config.port}: ${err.message}${hint}`);
        process.exit(1);
    });
    server.listen(config.port, config.host, () => {
        console.log(`Server is running on http://${config.host}:${config.port} (${store.name})`);
        if (movies.length === 0) console.log(`No movies yet, put some in ${config.moviesDir}`);
        for (const { title, genre } of movies) console.log(`  ${title} (${genre})`);
    });
}

main().catch((err) => {
    console.error(err.message);
    process.exit(1);
});
