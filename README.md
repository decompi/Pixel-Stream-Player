# Pixel Stream Player

Roflix: a movie menu inside Roblox that plays your own videos, with picture and sound, without uploading anything to Roblox.

- **Picture:** a small Node.js server converts the video with ffmpeg, and Roblox draws it pixel by pixel on `EditableImage`s. 1280x720 at 30 fps by default.
- **Sound:** rebuilt live in stereo out of thousands of tiny sine waves and some filtered noise, using only sounds that come with Roblox.
- **Menu:** artwork, rows, details and Continue Watching. There is no character, players go straight to it.

An older clip, from before the movie menu, 720p and sound were added:

https://github.com/decompi/Pixel-Stream-Player/assets/57551042/09ebced2-2ee9-4ebd-8e6b-3011bc9772bc

## Requirements

- [Node.js](https://nodejs.org) 22.15 or newer
- [ffmpeg](https://ffmpeg.org/download.html) installed and on your PATH (it comes with ffprobe, which is needed too)

## Setup

### 1. The server

```bash
cd vscode
npm install
cp .env.example .env
npm start
```

### 2. Movies

Make a `movies` folder next to `vscode` and drop videos in it (mp4, mkv, mov, webm, avi, m4v). They show up in the menu within about 20 seconds, no restart needed.

```
movies/
  Big Buck Bunny.mp4
  Big Buck Bunny.json    optional, the details
  Big Buck Bunny.jpg     optional, the artwork
  Comedy/                folders become rows in the menu
    Some Movie (2016).mp4
```

The details file can have any of these:

```json
{
    "title": "Big Buck Bunny",
    "year": 2008,
    "genre": "Animation",
    "description": "A giant rabbit gets his own back."
}
```

Without it the title and year come from the file, and without a picture the artwork is a frame from the video. `movies` is in `.gitignore`, so it never goes to GitHub.

A movie is converted the first time someone plays it. You can watch while that happens (skipping far ahead has to wait for it), and after that it's saved. A 10 minute video takes around 4 minutes on an M4 Mac.

### 3. Roblox

Put the scripts here:

| File | Type | Goes in |
|---|---|---|
| `roblox/shared/FrameDecoder.lua` | ModuleScript | ReplicatedStorage |
| `roblox/server/PixelStreamerHandler.lua` | Script | ServerScriptService |
| `roblox/client/Roflix.lua` | LocalScript | StarterPlayer > StarterPlayerScripts |
| `roblox/client/Ui.lua` | ModuleScript | inside `Roflix` |
| `roblox/client/VideoPlayer.lua` | ModuleScript | inside `Roflix` |
| `roblox/client/SoundSynth.lua` | ModuleScript | inside `Roflix` |
| `roblox/client/Tile.lua` | LocalScript, **Enabled off** | inside `Roflix` |

Name each one after its file. Then:

- Turn off **CharacterAutoLoads** on the Players service.
- In **Experience Settings > Security** turn on **Allow HTTP Requests** and **Allow Mesh / Image APIs**.

Press Play in Studio.

## Player keys

| Key | Controller | Does |
|---|---|---|
| Space or K | X | Play and pause |
| Left or J | LB | Back 10 seconds |
| Right or L | RB | Forward 10 seconds |
| M | Y | Mute |
| Backspace | B | Back to the menu |

## Settings

Everything is in `vscode/.env`. `WIDTH`, `HEIGHT`, `FPS` and `QUALITY` (`low`, `medium`, `high`) decide how good it looks and how much data each player downloads. Measured on a 10 minute video:

| Settings | Data per player | Saved size |
|---|---|---|
| 320x180 medium | 250 KB/s | 15 MB per minute |
| 640x360 high | 1.3 MB/s | 80 MB per minute |
| 1280x720 high (default) | 4.1 MB/s | 245 MB per minute |
| 1920x1080 high | 10 MB/s | 580 MB per minute |

At the default a 2 hour movie takes around 29 GB of disk. 720p ran at 60 fps in Studio on an M4 Mac. 1080p works, but it stuttered when the whole picture moves. Go lower if it lags. Published servers and real phones haven't been tested.

### Freeing up space

Converted movies are saved in `vscode/cache` and can get big. You can delete that folder whenever you want: stop the server, delete it, and start the server again. Movies get converted again the next time someone plays them. Changing the size, FPS or quality makes a new copy and leaves the old one there.

## MongoDB (optional)

By default the converted movies are saved in `vscode/cache`. To save them in MongoDB instead, for example so a hosted server doesn't need the video files:

1. Make a cluster on [MongoDB Atlas](https://www.mongodb.com/atlas).
2. Add a database user that can read and write.
3. Allow the IP address of the machine running the server.
4. Click **Connect**, choose **Drivers**, and copy the connection string.
5. Paste it into `MONGODB_URI` in `vscode/.env` with your password filled in. Characters like `@` or `/` in the password have to be URL encoded.

`npm start` prints `(mongodb)` instead of `(disk)` when it's being used. Never commit `.env`.

A long video in high quality won't fit in a free cluster. Set `STORAGE=disk` to keep that one on disk without removing `MONGODB_URI`.

## How it works

- ffmpeg scales the video and pipes raw frames to Node. Anything bigger than 640x360 is cut into tiles, and each tile gets its own process.
- Node splits them into 1 second chunks. Each frame only stores what changed since the last one, and the chunk is compressed with Zstd. Seconds where everything moves are saved with less detail so they don't stutter.
- The Roblox server fetches one second at a time over HTTP, caches it, and hands the parts to players who ask. That's 60 requests a minute per movie being watched, Roblox allows 500.
- The client buffers a few seconds ahead. Each tile is decoded in its own Actor, so they run on different CPU cores, and all tiles show a frame at the same moment.
- For the sound, Node rebuilds the real waveform out of about 3000 short bits of sine per second, each with an exact start, pitch, volume and left/right position. Long ones cover steady notes, very short ones cover drums and clicks. Whatever sines can't do is measured in 14 noise bands per side. It's all in `vscode/src/sound.js`, no audio libraries.
- Roblox plays that with a pool of 464 `AudioPlayer`s that loop one wave of the built-in oof sound, booked to the exact sample with `Play(time)`, plus filtered wind noise (the built-in falling sound).
- Everyone picks and controls their own movie. The artwork uses the same format, just one frame long.

## Good to know

- `localhost` only works in Studio. For a published game, host the server and change `SERVER_URL` in `PixelStreamerHandler.lua`.
- The sound is a rebuild and not the real recording. It's stereo and close, but dense music and pure tones like sirens can still sound a bit different.
- "Continue Watching" is forgotten when a player leaves.
- "Couldn't load this movie" usually means the server isn't running, or **Allow HTTP Requests** is off.
- `couldnt start on port 8080` means it's already running in another terminal. Stop that one or change `PORT`, and `SERVER_URL` with it.
- `roblox/studio` has the older version that used one part per pixel, kept for reference.
