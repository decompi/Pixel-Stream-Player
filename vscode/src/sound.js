const { zip } = require("./codec");

// roblox wont play audio thats not uploaded, but it can start and stop a sine wave at an EXACT time with
// AudioPlayer:Play(atTime). so this rebuilds the real waveform out of thousands of short bits of sine
// ("grains") every second, each one with the right pitch, volume, side and spot in the wave
// whatever sines cant do (wind, breathing, cymbals) gets filled in with noise
// SoundSynth.lua is the other half and just plays the list
const RATE = 48000;
const HALF = RATE / 2; // the fitting runs at half speed, sines only go up to 11k anyway
const STEPS = 60; // noise volumes per second
const BANDS = 14; // of noise, for each side
const NOISE_FROM = 200;
const NOISE_TO = 16000;
const PANS = 7; // spots from left to right
const POOL = 448; // how many players SoundSynth.lua has

// a player is taken a bit longer than its grain, it has to be booked early and roblox needs a moment after
const BOOK_BEFORE = 0.08;
const BOOK_AFTER = 0.03;
const BOOK_STEP = 0.005;

// roblox fades every sound in over 64 samples and theres no way to turn that off. if the grain before stays
// on for 28 more samples u cant hear the gap. measured it by playing a wave against its own opposite
// these are for the half speed samples, so half of that
const FADE_IN = 32;
const OVERLAP = 14;

const MAX_HZ = 10800;
const TAU = Math.PI * 2;
const TURN = TAU / HALF; // how far 1 hz turns in 1 sample

// one wave of the oof sound, same samples SoundSynth.lua loops. its not a perfect sine, and if the fitting
// knows exactly how its off it can cancel that out
const OOF = [
    0.5301, 0.6253, 0.7203, 0.7496, 0.8449, 0.8333, 0.7985, 0.7637, 0.7097, 0.6915,
    0.6118, 0.5063, 0.3839, 0.2475, 0.1037, 0.0150, -0.1039, -0.1956, -0.3609, -0.4668,
    -0.5661, -0.6523, -0.6895, -0.7588, -0.7843, -0.8291, -0.8926, -0.8749, -0.8665, -0.7715,
    -0.6851, -0.5328, -0.4059, -0.3203, -0.2076, -0.0889, 0.0618, 0.2257, 0.3157, 0.4361,
];
const SPOTS = OOF.length;
const OVERTONES = 8;
const TABLE = 4096;
// WAVES[n] has the first n + 1 overtones. high notes use less of them, roblox cant play those either
const WAVES = (() => {
    const parts = Array.from({ length: OVERTONES }, (_, k) => {
        let a = 0;
        let b = 0;
        OOF.forEach((value, i) => {
            a += (value * Math.cos((TAU * (k + 1) * i) / SPOTS)) / (SPOTS / 2);
            b += (value * Math.sin((TAU * (k + 1) * i) / SPOTS)) / (SPOTS / 2);
        });
        return { a, b };
    });
    const loud = Math.hypot(parts[0].a, parts[0].b);
    const turned = Math.atan2(parts[0].b, parts[0].a);
    let sum = new Float64Array(TABLE + 1);
    return parts.map(({ a, b }, k) => {
        sum = sum.map((value, i) => {
            const angle = (k + 1) * ((TAU * i) / TABLE + turned);
            return value + (a * Math.cos(angle) + b * Math.sin(angle)) / loud;
        });
        return sum;
    });
})();
const waveFor = (hz) => WAVES[Math.max(0, Math.min(OVERTONES - 1, Math.floor(11000 / hz) - 1))];

// long looks first. they can tell notes in a chord apart but smear everything that moves, so every next
// pass is shorter and only gets what the ones before it couldnt explain
// steady = only keep it if its really the same note the whole time. leftover = skip it if its already good
const PASSES = [
    { size: 4096, hop: 1024, from: 28, to: 6000, steady: true },
    { size: 2048, hop: 512, from: 28, to: 500 },
    { size: 1024, hop: 256, from: 500, to: 4200 },
    { size: 512, hop: 192, from: 4200, to: MAX_HZ },
    { size: 512, hop: 128, from: 60, to: MAX_HZ, leftover: 0.01 },
    { size: 128, hop: 48, from: 300, to: MAX_HZ, leftover: 0.1, hits: true }, // drums and clicks
];

// everything works on one second at a time, with some of the past and future around it
const PAST = HALF * 1.25;
const FUTURE = HALF * 0.75;
const LOOKAHEAD = 2400; // how much of the future has to be there before a second can start
const SPAN = PAST + HALF + FUTURE;

// plain old radix 2 fft, everything that can be worked out once is
class Fft {
    constructor(size) {
        this.size = size;
        this.re = new Float64Array(size);
        this.im = new Float64Array(size);
        this.cos = new Float64Array(size / 2);
        this.sin = new Float64Array(size / 2);
        this.window = new Float64Array(size);
        this.flip = new Uint32Array(size);
        const bits = Math.log2(size);
        for (let i = 0; i < size; i++) {
            const angle = (TAU * i) / size;
            if (i < size / 2) {
                this.cos[i] = Math.cos(angle);
                this.sin[i] = -Math.sin(angle);
            }
            this.window[i] = 0.5 - 0.5 * Math.cos(angle);
            this.flip[i] = (this.flip[i >> 1] >> 1) | ((i & 1) << (bits - 1));
        }
    }

    run(samples, center) {
        const { size, re, im, cos, sin, window, flip } = this;
        const start = center - size / 2;
        for (let i = 0; i < size; i++) {
            re[flip[i]] = (samples[start + i] || 0) * window[i];
            im[flip[i]] = 0;
        }
        for (let length = 2; length <= size; length *= 2) {
            const half = length / 2;
            const step = size / length;
            for (let i = 0; i < size; i += length) {
                for (let k = 0; k < half; k++) {
                    const a = i + k;
                    const b = a + half;
                    const c = cos[k * step];
                    const s = sin[k * step];
                    const r = re[b] * c - im[b] * s;
                    const m = re[b] * s + im[b] * c;
                    re[b] = re[a] - r;
                    im[b] = im[a] - m;
                    re[a] += r;
                    im[a] += m;
                }
            }
        }
    }

    power(i) {
        return this.re[i] ** 2 + this.im[i] ** 2;
    }
}

// throws away everything above 11k so it fits in half the samples
const FILTER = (() => {
    const size = 47;
    const taps = Array.from({ length: size }, (_, i) => {
        const t = i - (size - 1) / 2;
        const fade = 0.42 - 0.5 * Math.cos((TAU * (i + 0.5)) / size) + 0.08 * Math.cos((2 * TAU * (i + 0.5)) / size);
        return (t === 0 ? 0.47 : Math.sin(Math.PI * 0.47 * t) / (Math.PI * t)) * fade;
    });
    const total = taps.reduce((a, b) => a + b);
    return Float64Array.from(taps, (tap) => tap / total);
})();
function halve(from, to, start, end) {
    for (let i = start; i < end; i++) {
        let sum = 0;
        for (let k = 0; k < FILTER.length; k++) sum += FILTER[k] * (from[2 * i + k - 23] || 0);
        to[i] = sum;
    }
}

// every grain clicks a tiny bit when it starts and stops. u cant hear one, but 3000 a second sound like hiss
// all the clicks are above the highest grain, so SoundSynth.lua cuts off everything up there. the noise is
// added after that so it can still do the real highs. same 4 filters here, so we know whats left
const CUT = 11500; // hz
const CUT_SHAPE = [0.5098, 0.6013, 0.8999, 2.5629];
function cutHighs(samples) {
    const out = Float32Array.from(samples);
    const angle = (TAU * CUT) / RATE;
    const cos = Math.cos(angle);
    for (const q of CUT_SHAPE) {
        const alpha = Math.sin(angle) / 2 / q;
        const b = (1 - cos) / 2 / (1 + alpha);
        const a1 = (-2 * cos) / (1 + alpha);
        const a2 = (1 - alpha) / (1 + alpha);
        let x1 = 0;
        let x2 = 0;
        let y1 = 0;
        let y2 = 0;
        for (let i = 0; i < out.length; i++) {
            const x = out[i];
            const y = b * (x + 2 * x1 + x2) - a1 * y1 - a2 * y2;
            x2 = x1;
            x1 = x;
            y2 = y1;
            y1 = y;
            out[i] = y;
        }
    }
    return out;
}

// how loud a pitch sounds to us compared to how loud it really is (its the standard A weighting curve)
function loudness(hz) {
    const f = hz * hz;
    return (1.2589 * 148693636 * f * f) /
        ((f + 424.36) * Math.sqrt((f + 11599.29) * (f + 544496.41)) * (f + 148693636));
}

// roughly how many "steps" apart two pitches are to our ears
const bark = (hz) => 13 * Math.atan(0.00076 * hz) + 3.5 * Math.atan((hz / 7500) ** 2);

// both on a log scale, thats how ears work. 0 volume means off and 255 is 2, since a hard left grain
// can need more than 1
const packPitch = (hz) => Math.round(Math.log2(hz / 20) * 6400);
const packVolume = (amp) => (amp < 1e-5 ? 0 : Math.max(0, Math.min(255, Math.round(255 + (20 * Math.log10(amp / 2)) / 0.375))));
const unpackVolume = (byte) => 2 * 10 ** (((byte - 255) * 0.375) / 20);

const TOO_QUIET = 10 ** (-45 / 20);

const side = (pan) => ((pan / (PANS - 1)) * Math.PI) / 2;

class SoundEncoder {
    constructor() {
        const full = () => new Float32Array(SPAN * 2);
        const half = () => new Float32Array(SPAN);
        this.real = [full(), full()]; // left and right how it should sound
        this.ours = [full(), full()]; // what our grains add up to
        this.left = half();
        this.right = half();
        this.middle = half();
        this.rest = new Float64Array(SPAN); // the middle minus every grain so far
        this.filled = PAST * 2;
        this.halved = PAST; // how far the half speed ones are done
        this.booked = new Uint16Array(Math.ceil(SPAN / HALF / BOOK_STEP) + 40);
        this.ffts = new Map();
        this.second = 0;
        this.samples = 0;
        this.waiting = null; // grains of the second before, its noise needs to know what comes after it
    }

    fft(size) {
        if (!this.ffts.has(size)) this.ffts.set(size, new Fft(size));
        return this.ffts.get(size);
    }

    // takes any amount of stereo samples (left right left right), gives back the seconds that got finished
    add(piece) {
        const done = [];
        const [left, right] = this.real;
        const count = piece.length / 2;
        this.samples += count;
        for (let i = 0; i < count; i++) {
            left[this.filled] = piece[2 * i];
            right[this.filled] = piece[2 * i + 1];
            if (++this.filled === (PAST + HALF + LOOKAHEAD) * 2) this.encodeSecond(done);
        }
        return done;
    }

    finish() {
        const done = [];
        const seconds = Math.ceil(this.samples / RATE);
        // the buffers are still full of zeros after the end, so just keep going
        while (this.second < seconds) this.encodeSecond(done);
        if (this.waiting) {
            this.slide();
            done.push(this.pack());
        }
        return done;
    }

    encodeSecond(done) {
        const { real, left, right, middle, rest } = this;
        const end = PAST + HALF + LOOKAHEAD - 24;
        halve(real[0], left, this.halved, end);
        halve(real[1], right, this.halved, end);
        for (let i = this.halved; i < end; i++) {
            middle[i] = (left[i] + right[i]) / 2;
            rest[i] += middle[i];
        }
        this.halved = end;

        const grains = this.place(this.choose(PASSES.flatMap((pass) => this.look(pass))));
        for (const grain of grains) this.draw(grain);
        // now the second before knows everything thats in it
        if (this.waiting) done.push(this.pack());
        this.waiting = grains;
        this.slide();
        this.second++;
    }

    // moves everything one second back
    slide() {
        for (const list of [...this.real, ...this.ours]) {
            list.copyWithin(0, RATE);
            list.fill(0, list.length - RATE);
        }
        for (const list of [this.left, this.right, this.middle, this.rest]) {
            list.copyWithin(0, HALF);
            list.fill(0, SPAN - HALF);
        }
        const steps = 1 / BOOK_STEP;
        this.booked.copyWithin(0, steps);
        this.booked.fill(0, this.booked.length - steps);
        this.filled -= RATE;
        this.halved -= HALF;
    }

    // finds the volume and the spot in the wave that explain the most of whats left, for a pitch and a time
    fit(grain) {
        const { rest } = this;
        const { start, end, hz } = grain;
        const turn = hz * TURN;
        const stepCos = Math.cos(turn);
        const stepSin = Math.sin(turn);
        const middle = (start + end) / 2;
        let c = Math.cos(turn * (start - middle));
        let s = Math.sin(turn * (start - middle));
        let cc = 1e-9;
        let ss = 1e-9;
        let cs = 0;
        let xc = 0;
        let xs = 0;
        const last = end + OVERLAP;
        for (let i = start; i < last; i++) {
            const fade = i - start < FADE_IN ? (i - start + 0.5) / FADE_IN : 1;
            const a = c * fade;
            const b = s * fade;
            cc += a * a;
            ss += b * b;
            cs += a * b;
            xc += rest[i] * a;
            xs += rest[i] * b;
            const next = c * stepCos - s * stepSin;
            s = s * stepCos + c * stepSin;
            c = next;
        }
        const size = cc * ss - cs * cs;
        if (size < 1e-6 * cc * ss) {
            grain.a = xc / cc;
            grain.b = 0;
        } else {
            grain.a = (xc * ss - xs * cs) / size;
            grain.b = (xs * cc - xc * cs) / size;
        }
        grain.gain = grain.a * xc + grain.b * xs;
        return grain;
    }

    // -1 takes the grain out of whats left, 1 puts it back
    put(grain, sign) {
        const { rest } = this;
        const { start, end, hz, a, b } = grain;
        const wave = waveFor(hz);
        const amp = sign * Math.hypot(a, b);
        const step = (hz / HALF) * TABLE;
        let at = ((hz * TURN * (start - end)) / 2 - Math.atan2(b, a)) / TAU * TABLE;
        at -= TABLE * Math.floor(at / TABLE);
        const last = end + OVERLAP;
        for (let i = start; i < last; i++) {
            const fade = i - start < FADE_IN ? (i - start + 0.5) / FADE_IN : 1;
            const spot = at | 0;
            rest[i] += amp * fade * (wave[spot] + (wave[spot + 1] - wave[spot]) * (at - spot));
            at += step;
            if (at >= TABLE) at -= TABLE;
        }
    }

    // if whats left still has a bit of the note in it that speeds up or slows down, the pitch was a lil off
    // gives back a better grain, or the same one if that didnt help. neither is taken out of the rest
    tune(grain) {
        const { rest } = this;
        const { start, end, hz, a, b } = grain;
        this.put(grain, -1);
        const turn = hz * TURN;
        const stepCos = Math.cos(turn);
        const stepSin = Math.sin(turn);
        const middle = (start + end) / 2;
        let c = Math.cos(turn * (start - middle));
        let s = Math.sin(turn * (start - middle));
        let sum = 0;
        let size = 1e-12;
        const last = end + OVERLAP;
        for (let i = start; i < last; i++) {
            const pull = (i - middle) * (b * c - a * s);
            sum += rest[i] * pull;
            size += pull * pull;
            const next = c * stepCos - s * stepSin;
            s = s * stepCos + c * stepSin;
            c = next;
        }
        this.put(grain, 1);
        const most = (0.35 * HALF) / (end - start);
        const better = hz + Math.max(-most, Math.min(most, sum / size / TURN));
        const tuned = this.fit({ ...grain, hz: Math.max(20, Math.min(MAX_HZ + 100, better)) });
        return tuned.gain > grain.gain ? tuned : grain;
    }

    energy(list, start, end) {
        let sum = 0;
        for (let i = start; i < end; i++) sum += list[i] * list[i];
        return sum;
    }

    // the loudest tone of the real sound around one moment
    loudest(size, center) {
        const fft = this.fft(size);
        fft.run(this.middle, center);
        let most = 0;
        for (let i = 1; i < size / 2; i++) most = Math.max(most, Math.sqrt(fft.power(i)) * loudness((i * HALF) / size));
        return (most * 4) / size;
    }

    // the strongest tones around one moment, without the ones u wouldnt hear anyway
    tones(pass, center) {
        const { size, from, to, steady } = pass;
        const fft = this.fft(size);
        fft.run(steady ? this.middle : this.rest, center);
        const width = HALF / size;
        const first = Math.max(1, Math.floor(from / width));
        const last = Math.min(size / 2 - 2, Math.ceil(to / width));
        const found = [];
        let before = fft.power(first - 1);
        let power = fft.power(first);
        for (let i = first; i <= last; i++) {
            const after = fft.power(i + 1);
            if (power > before && power >= after) {
                // the real top is somewhere between the bins, fit a curve through the 3 points to find it
                const a = Math.log(before + 1e-20);
                const b = Math.log(power + 1e-20);
                const c = Math.log(after + 1e-20);
                const hz = (i + (0.5 * (a - c)) / (a - 2 * b + c)) * width;
                const amp = (Math.sqrt(power) * 4) / size;
                if (hz >= from && hz < to && amp > 4e-5) found.push({ hz, loud: amp * loudness(hz), bark: bark(hz) });
            }
            before = power;
            power = after;
        }
        found.sort((a, b) => b.loud - a.loud);
        // u cant hear something this quiet next to something this loud, and there can be hundreds of them
        const floor = this.loudest(size, center) * TOO_QUIET;
        const kept = [];
        const most = pass.leftover ? 24 : 64;
        for (const tone of found) {
            if (kept.length === most || tone.loud < floor) break;
            // a loud tone hides quiet ones right next to it
            const hidden = kept.some((other) => {
                const distance = Math.abs(other.bark - tone.bark);
                return distance < 1.5 && tone.loud < other.loud * 10 ** (-(24 + 16 * distance) / 20);
            });
            if (!hidden) kept.push(tone);
        }
        return kept;
    }

    // is there still something in this bit thats worth another try
    worthALook({ leftover, hits }, start, end) {
        const { rest, middle } = this;
        const now = this.energy(rest, start, end);
        if (now < leftover * this.energy(middle, start, end) || now < 1e-8 * (end - start)) return false;
        // a hit is way louder than everything right around it
        return !hits || now / (end - start) > (3 * this.energy(rest, start - 480, end + 480)) / (end - start + 960);
    }

    look(pass) {
        const { hop } = pass;
        const zero = this.second * HALF - PAST; // where in the movie our buffers start
        const grains = [];
        for (let k = Math.ceil((zero + PAST) / hop); k * hop < zero + PAST + HALF; k++) {
            const start = k * hop - zero;
            const end = start + hop;
            if (pass.leftover && !this.worthALook(pass, start, end)) continue;
            const tones = this.tones(pass, start + hop / 2);
            for (const { hz } of tones) {
                const grain = this.tune(this.fit({ start, end, hz, crowd: tones.length }));
                this.put(grain, -1);
                grains.push(grain);
            }
        }

        // the first ones got fitted while the others were still in the way, so everyone goes again
        const kept = [];
        for (const old of grains) {
            this.put(old, 1);
            const grain = this.tune(this.fit(old));
            const before = this.energy(this.rest, grain.start, grain.end) + 1e-12;
            if (Math.hypot(grain.a, grain.b) < 5e-5) continue;
            if (pass.leftover && grain.gain < 0.02 * before) continue;
            if (pass.steady && !this.isSteady(grain)) continue;
            this.put(grain, -1);
            kept.push(grain);
        }
        return pass.hits ? kept : this.glue(kept, pass);
    }

    // looks at every quarter by itself, they all have to be the same wave
    isSteady({ start, end, hz, a, b }) {
        const { rest } = this;
        const length = (end - start) / 4;
        const middle = (start + end) / 2;
        for (let k = 0; k < 4; k++) {
            let c = 0;
            let s = 0;
            for (let i = start + k * length; i < start + (k + 1) * length; i++) {
                const angle = hz * TURN * (i - middle);
                c += (rest[i] * Math.cos(angle)) / (length / 2);
                s += (rest[i] * Math.sin(angle)) / (length / 2);
            }
            if ((c - a) ** 2 + (s - b) ** 2 > 0.3 * (a * a + b * b)) return false;
        }
        return true;
    }

    // one long grain is cheaper than 2 short ones, so glue them together if it still fits
    glue(grains, { size }) {
        const starts = new Map();
        for (const grain of grains) {
            if (!starts.has(grain.start)) starts.set(grain.start, []);
            starts.get(grain.start).push(grain);
        }
        const out = [];
        for (const first of grains.sort((a, b) => a.start - b.start || a.hz - b.hz)) {
            if (first.used) continue;
            let grain = first;
            for (let tries = 0; tries < 7; tries++) {
                let next = null;
                for (const other of starts.get(grain.end) ?? []) {
                    const distance = Math.abs(other.hz - grain.hz);
                    if (other.used || distance > Math.max(6, (HALF / size) * 0.5)) continue;
                    if (!next || distance < Math.abs(next.hz - grain.hz)) next = other;
                }
                if (!next) break;
                const louder = Math.hypot(grain.a, grain.b) / Math.hypot(next.a, next.b);
                if (louder > 1.35 || louder < 0.74) break;

                const { start, crowd } = grain;
                const { end } = next;
                const split = this.energy(this.rest, start, end + OVERLAP);
                this.put(grain, 1);
                this.put(next, 1);
                const long = grain.end - grain.start;
                const more = end - next.start;
                let both = this.fit({ start, end, crowd, hz: (grain.hz * long + next.hz * more) / (long + more) });
                both = this.tune(this.tune(both));
                this.put(both, -1);
                const worse = this.energy(this.rest, start, end + OVERLAP) - split;
                // be picky if its just a few notes since u hear every mistake, busy music hides them
                const okay = 0.004 + 0.036 * Math.min(1, Math.max(0, (crowd - 8) / 24));
                if (worse > Math.max(1e-10, (okay * (both.a ** 2 + both.b ** 2) * (long + more)) / 2)) {
                    this.put(both, 1);
                    this.put(grain, -1);
                    this.put(next, -1);
                    break;
                }
                next.used = true;
                grain = both;
            }
            out.push(grain);
        }
        return out;
    }

    // there isnt a player for everything, so the ones u would miss the most go first
    choose(grains) {
        const { booked } = this;
        for (const grain of grains) {
            const { a, b, hz, start, end } = grain;
            // high stuff counts half, the noise can do that part pretty well too
            grain.worth = Math.hypot(a, b) * loudness(hz) * Math.sqrt(Math.min(end - start, 1024)) * (hz > 4200 ? 0.5 : 1);
        }
        const kept = [];
        for (const grain of grains.sort((a, b) => b.worth - a.worth)) {
            const first = Math.max(0, Math.floor((grain.start / HALF - BOOK_BEFORE) / BOOK_STEP));
            const last = Math.ceil((grain.end / HALF + BOOK_AFTER) / BOOK_STEP);
            let full = false;
            for (let i = first; i <= last && !full; i++) full = booked[i] >= POOL;
            if (full) {
                this.put(grain, 1);
                continue;
            }
            for (let i = first; i <= last; i++) booked[i]++;
            kept.push(grain);
        }
        // some are gone now, so the ones that stayed can do better
        for (let again = 0; again < 2; again++) {
            for (let i = 0; i < kept.length; i++) {
                this.put(kept[i], 1);
                this.fit(kept[i]);
                if (again === 0) kept[i] = this.tune(kept[i]);
                this.put(kept[i], -1);
            }
        }
        return kept;
    }

    // turns them into what roblox needs: when, how long, what pitch, where in the wave, how loud, what side
    place(grains) {
        const { left, right } = this;
        const out = [];
        for (const { start, end, hz, a, b } of grains) {
            const turn = hz * TURN;
            const middle = (start + end) / 2;
            let l = 0;
            let r = 0;
            for (let i = start; i < end; i++) {
                const value = a * Math.cos(turn * (i - middle)) + b * Math.sin(turn * (i - middle));
                l += left[i] * value;
                r += right[i] * value;
            }
            l = Math.max(l, 0);
            r = Math.max(r, 0);
            const pan = l + r > 0 ? Math.round((Math.atan2(r, l) / (Math.PI / 2)) * (PANS - 1)) : (PANS - 1) / 2;
            const volume = packVolume((2 * Math.hypot(a, b)) / (Math.cos(side(pan)) + Math.sin(side(pan))));
            if (volume === 0) continue;

            // it can only start on one of 40 spots in the wave, so move it by a few samples to
            // whenever the wave is closest to one of those
            const at = (start - PAST) * 2;
            const angle = turn * (start - middle) - Math.atan2(b, a);
            let best = { off: Infinity };
            for (let move = -3; move <= 3; move++) {
                if (at + move < 0 || at + move >= RATE) continue;
                const spot = ((angle + (turn / 2) * move) / TAU) * SPOTS;
                const off = Math.abs(spot - Math.round(spot)) + Math.abs(move) * 0.01;
                if (off < best.off) best = { off, move, spot: ((Math.round(spot) % SPOTS) + SPOTS) % SPOTS };
            }
            out.push({
                at: at + best.move,
                length: (end - start + OVERLAP) * 2 - best.move,
                pitch: packPitch(hz),
                spot: best.spot,
                volume,
                pan,
            });
        }
        return out.sort((a, b) => a.at - b.at);
    }

    // does what roblox will do with it, so the noise knows what it still has to add
    draw({ at, length, pitch, spot, volume, pan }) {
        const [left, right] = this.ours;
        const hz = 20 * 2 ** (pitch / 6400);
        const wave = waveFor(hz / 2);
        const amp = unpackVolume(volume);
        const l = amp * Math.cos(side(pan));
        const r = amp * Math.sin(side(pan));
        const step = (hz / RATE) * TABLE;
        const start = PAST * 2 + at;
        const end = Math.min(left.length, start + length);
        let angle = (spot / SPOTS) * TABLE;
        for (let i = start; i < end; i++) {
            const fade = i - start < FADE_IN * 2 ? (i - start + 0.5) / (FADE_IN * 2) : 1;
            const near = angle | 0;
            const value = fade * (wave[near] + (wave[near + 1] - wave[near]) * (angle - near));
            left[i] += value * l;
            right[i] += value * r;
            angle += step;
            if (angle >= TABLE) angle -= TABLE;
        }
    }

    // how much every band is missing, for the second thats right before the current one
    noise(which) {
        const real = this.real[which];
        const ours = cutHighs(this.ours[which]);
        const missing = this.missing ??= new Float32Array(real.length);
        for (let i = 0; i < real.length; i++) missing[i] = real[i] - ours[i];

        const long = this.fft(1024);
        const short = this.fft(256);
        const bands = (fft, samples, center) => {
            fft.run(samples, center);
            return NOISE_EDGES.slice(1).map((high, band) => {
                const first = Math.round((NOISE_EDGES[band] * fft.size) / RATE);
                const last = Math.max(first + 1, Math.round((high * fft.size) / RATE));
                let sum = 0;
                for (let i = first; i < last; i++) sum += fft.power(i);
                return sum;
            });
        };
        const out = new Uint8Array(BANDS * STEPS);
        for (let step = 0; step < STEPS; step++) {
            const center = PAST * 2 - RATE + ((step + 0.5) * RATE) / STEPS;
            const want = bands(long, real, center);
            const have = bands(long, ours, center);
            const left = bands(long, missing, center);
            const looks = [-300, -150, 0, 150, 300].map((offset) => bands(short, missing, center + offset));
            for (let band = 0; band < BANDS; band++) {
                // leave a lil bit out, a clean note thats 1% too quiet doesnt need hiss on top
                // the highest band gets even less, most movies stop halfway through it but the noise fills all of it
                const enough = band === BANDS - 1 ? 0.6 : 0.88;
                let sum = Math.max(0, Math.min(want[band] * enough - have[band], left[band]));
                // if its only there for a moment its a click, and noise would smear it all over the place
                const levels = looks.map((look) => look[band]).sort((a, b) => a - b);
                const average = levels.reduce((a, b) => a + b) / levels.length;
                if (average > 0) sum *= Math.min(1, (3 * levels[2]) / average);
                out[band * STEPS + step] = packVolume((Math.sqrt(sum / 1.5) * 4) / long.size);
            }
        }
        return out;
    }

    // how many grains there are (u32), then one list for each thing about them (zips way better than one
    // grain after another), then the noise volumes for left and right
    pack() {
        const grains = this.waiting;
        this.waiting = null;
        const u16 = (key) => Buffer.from(Uint16Array.from(grains, (grain) => grain[key]).buffer);
        const u8 = (key) => Buffer.from(Uint8Array.from(grains, (grain) => grain[key]));
        return zip(Buffer.concat([
            Buffer.from(Uint32Array.of(grains.length).buffer),
            u16("at"), u16("length"), u16("pitch"),
            u8("spot"), u8("volume"), u8("pan"),
            this.noise(0), this.noise(1),
        ]));
    }
}

const NOISE_EDGES = Array.from({ length: BANDS + 1 }, (_, band) => NOISE_FROM * (NOISE_TO / NOISE_FROM) ** (band / BANDS));

module.exports = { SoundEncoder, RATE };
