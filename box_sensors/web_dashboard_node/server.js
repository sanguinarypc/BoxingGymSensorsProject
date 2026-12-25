const crypto = require('crypto');
const express = require('express');
const fs = require('fs');
const path = require('path');
const cors = require('cors');
const bodyParser = require('body-parser');
const { rateLimit } = require('express-rate-limit');

const app = express();
app.disable('x-powered-by');
// The public server is reached through the local Linux reverse proxy.
// Trust forwarded client IPs only when they come from that loopback proxy.
app.set('trust proxy', 'loopback');
const PORT = process.env.PORT || 3000;

// Update Paths to use separated data directory
const DATA_DIR = path.join(__dirname, '../data');
const DATA_FILE = path.join(DATA_DIR, 'data.json');
const HISTORY_DIR = path.join(DATA_DIR, 'history');
const KEY_FILE = path.join(DATA_DIR, 'dashboard.key');

// Ensure directories exist
if (!fs.existsSync(DATA_DIR)) {
    try { fs.mkdirSync(DATA_DIR); } catch (e) { console.error("Error creating data dir:", e); }
}
if (!fs.existsSync(HISTORY_DIR)) {
    try { fs.mkdirSync(HISTORY_DIR); } catch (e) { console.error("Error creating history dir:", e); }
}

// Middleware
app.use(cors()); // Allow cross-origin requests (for Flutter app)
// Two separate counters (18/12/2026): punches from the phone and dashboard page reads.
// With one shared limit of 300/min, a fast match (~390 punches/min) plus the page polling
// every 1 s from the same address got 429s and the Match Total lost punches.
// 1200/min = 20/s: the sensors debounce 200 ms, so at most ~10 punches/s for both boxers.
function makeLimiter(limit) {
    return rateLimit({
        windowMs: 60 * 1000,
        limit,
        standardHeaders: 'draft-8',
        legacyHeaders: false,
        message: { error: 'Too many requests, please try again shortly' }
    });
}
const punchLimiter = makeLimiter(1200); // POST /api/data from the phone
const readLimiter = makeLimiter(1200);  // dashboard pages (polling 1/s each), history, clear
app.use('/api', (req, res, next) =>
    (req.method === 'POST' ? punchLimiter : readLimiter)(req, res, next));
app.use(bodyParser.json({ limit: '1mb' }));
app.use(express.static('public')); // Serve static files (dashboard)

// Everyone may watch, but only a phone that sends the dashboard key may write or clear.
// The key is never in the code: it is the text of KEY_FILE, next to the matches.
// No file: no key is asked. An empty or unreadable file refuses everyone.
// Read on every use, so a new key works without a restart.
function checkKey(req) {
    let key = '';
    try {
        key = fs.readFileSync(KEY_FILE, 'utf8').trim();
    } catch (e) {
        if (e.code === 'ENOENT') return { required: false, valid: true };
        console.error('Cannot read the dashboard key file:', e.code);
    }
    const hash = (text) => crypto.createHash('sha256').update(text).digest();
    const sent = req.get('X-Dashboard-Key') || '';
    return { required: true, valid: key !== '' && crypto.timingSafeEqual(hash(sent), hash(key)) };
}

// Answers 401 and returns false when the key is missing or wrong.
function mayWrite(req, res) {
    if (checkKey(req).valid) return true;
    res.status(401).json({ error: 'Wrong or missing dashboard key' });
    return false;
}

// Who won and how, sent by the phone with MatchEnd when the user ends the match.
// Same codes as WinMethod in the app.
const WINNERS = ['BlueBoxer', 'RedBoxer', 'Draw', ''];
const WIN_METHODS = ['WP', 'WP-FOUL', 'KO', 'RSC', 'RSC-I', 'ABD', 'DSQ', 'DQB', 'WO', 'DKO', 'BDSQ', 'NC'];

// Helper to read data
function readData() {
    if (!fs.existsSync(DATA_FILE)) return [];
    try {
        const raw = fs.readFileSync(DATA_FILE, 'utf8');
        return JSON.parse(raw) || [];
    } catch (e) {
        return [];
    }
}

// Helper to write data
function writeData(data) {
    fs.writeFileSync(DATA_FILE, JSON.stringify(data, null, 2));
}

// API: Is a key needed, and is the one sent correct?
app.get('/api/key', (req, res) => {
    res.setHeader('Cache-Control', 'no-store');
    res.json(checkKey(req));
});

// API: Get Data (Live Feed)
app.get('/api/data', (req, res) => {
    // Cache busting headers
    res.setHeader('Cache-Control', 'no-cache, no-store, must-revalidate');
    res.setHeader('Pragma', 'no-cache');
    res.setHeader('Expires', '0');

    // Clear data action
    if (req.query.action === 'clear') {
        if (!mayWrite(req, res)) return;
        // Archive first
        const currentData = readData();
        if (currentData.length > 0) {
            const timestamp = new Date().toISOString().replace(/[:.]/g, '-');
            const archivePath = path.join(HISTORY_DIR, `match_${timestamp}.json`);
            fs.writeFileSync(archivePath, JSON.stringify(currentData, null, 2));
        }

        writeData([]);
        return res.json({ success: true, message: 'Data cleared and archived' });
    }

    const data = readData();
    // Return most recent first (like PHP version)
    // Assuming data is appended, so reverse it
    res.json(data.reverse());
});

// When a match started, who won and how, and the punches of each boxer.
const isMatchEnd = (p) => p.punchBy === 'System' && p.force === 'MatchEnd';
function matchResult(data) {
    const end = data.filter(isMatchEnd).pop();
    return {
        startedAt: data[0]?.receivedAt, // The file's own time is when it was archived.
        ended: !!end,
        winner: end?.winner,
        winMethod: end?.winMethod,
        blue: data.filter(p => p.punchBy === 'BlueBoxer').length,
        red: data.filter(p => p.punchBy === 'RedBoxer').length
    };
}

// Result of an archived match for the history list. Archived files change only
// in /api/result, so each one is read only once.
const historyResults = new Map();
function historyResult(filename) {
    if (!historyResults.has(filename)) {
        let result = null; // Unreadable file: listed without a result.
        try {
            result = matchResult(JSON.parse(fs.readFileSync(path.join(HISTORY_DIR, filename), 'utf8')));
        } catch (e) {
            console.error('Failed to read history file:', filename);
        }
        historyResults.set(filename, result);
    }
    return historyResults.get(filename);
}

// API: List History
app.get('/api/history', (req, res) => {
    try {
        const files = fs.readdirSync(HISTORY_DIR)
            .filter(f => f.startsWith('match_') && f.endsWith('.json'))
            .map(f => {
                const stat = fs.statSync(path.join(HISTORY_DIR, f));
                return {
                    filename: f,
                    name: f.replace('match_', '').replace('.json', '').replace(/-/g, ' '),
                    time: Math.floor(stat.mtimeMs / 1000), // Unix timestamp in seconds
                    size: stat.size,
                    result: historyResult(f)
                };
            })
            .sort((a, b) => b.time - a.time); // Newest first

        res.json(files);
    } catch (e) {
        res.status(500).json({ error: 'Failed to list history' });
    }
});

// API: Get History File
app.get('/api/history/:filename', (req, res) => {
    const requestedFilename = req.params.filename;

    // Only serve a history file whose exact name came from our own directory.
    // Request-controlled text is never used directly to construct a path.
    try {
        const safeFilename = fs.readdirSync(HISTORY_DIR)
            .filter(f => f.startsWith('match_') && f.endsWith('.json'))
            .find(f => f === requestedFilename);

        if (!safeFilename) return res.status(404).send('Not found');

        res.sendFile(safeFilename, { root: HISTORY_DIR });
    } catch (e) {
        res.status(500).send('Failed to read history');
    }
});

// API: Change who won a match and how (Change result in the app)
app.post('/api/result', (req, res) => {
    if (!mayWrite(req, res)) return;
    const { startedAt, blue, red, winner, winMethod } = req.body || {};
    if (![startedAt, blue, red].every(Number.isFinite)
        || !WINNERS.includes(winner) || !WIN_METHODS.includes(winMethod)) {
        return res.status(400).json({ error: 'Invalid result' });
    }

    try {
        // The phone and the dashboard share no match number. The same match reached
        // us from 30 s before (clocks differ) to 60 s after its Start on the phone
        // (countdown up to 30 s, retries), and never has more punches than the phone.
        const [match] = [
            { file: DATA_FILE, result: matchResult(readData()) },
            ...fs.readdirSync(HISTORY_DIR)
                .filter(f => f.startsWith('match_') && f.endsWith('.json'))
                .map(f => ({ file: path.join(HISTORY_DIR, f), name: f, result: historyResult(f) }))
        ]
            .map(m => ({ ...m, delay: Date.parse(m.result?.startedAt) - startedAt }))
            .filter(m => m.delay >= -30000 && m.delay <= 60000
                && m.result.blue <= blue && m.result.red <= red)
            .sort((a, b) => Math.abs(a.delay) - Math.abs(b.delay));
        if (!match) return res.status(404).json({ error: 'Match not found' });

        const data = JSON.parse(fs.readFileSync(match.file, 'utf8'));
        let end = data.filter(isMatchEnd).pop();
        if (!end) { // Its MatchEnd never came (no internet, app closed).
            const last = data[data.length - 1];
            end = {
                id: Date.now().toString(), device: 'System', punchBy: 'System', count: '0',
                time: last.time, force: 'MatchEnd', round: last.round, receivedAt: new Date().toISOString()
            };
            data.push(end);
        }
        end.winner = winner;
        end.winMethod = winMethod;

        // Whole file or nothing, and with its old time, which orders the history.
        const { atime, mtime } = fs.statSync(match.file);
        fs.writeFileSync(`${match.file}.tmp`, JSON.stringify(data, null, 2));
        fs.utimesSync(`${match.file}.tmp`, atime, mtime);
        fs.renameSync(`${match.file}.tmp`, match.file);
        historyResults.delete(match.name);
        res.json({ success: true });
    } catch (e) {
        console.error('Failed to change a result:', e.message);
        res.status(500).json({ error: 'Failed to change the result' });
    }
});

// API: Health Check (Best Practice)
app.get('/health', (req, res) => {
    res.status(200).send('ok');
});

// API: Receive Data (from Flutter App)
app.post('/api/data', (req, res) => {
    if (!mayWrite(req, res)) return;
    const rawData = req.body;

    // Strict Validation: Reject if main fields are missing
    if (!rawData.oppositeDevice || !rawData.sensorValue) {
        console.warn("Rejected invalid request:", rawData);
        return res.status(400).json({ error: 'Missing Required Fields (oppositeDevice, sensorValue)' });
    }

    // Map Flutter keys to Dashboard keys (Matching receiver.php logic)
    // Flutter sends: deviceStr, oppositeDevice, punchCount, timestamp, sensorValue, roundId
    const newData = {
        id: rawData.id || Date.now().toString(), // Helper for React keys
        device: rawData.deviceStr || 'Unknown',
        punchBy: rawData.oppositeDevice || 'Unknown', // <--- Crucial mapping
        count: rawData.punchCount || '0',
        time: rawData.timestamp || new Date().toTimeString().split(' ')[0],
        force: rawData.sensorValue || '0',
        round: rawData.roundId || '1',
        receivedAt: new Date().toISOString()
    };
    if (WINNERS.includes(rawData.winner) && WIN_METHODS.includes(rawData.winMethod)) {
        newData.winner = rawData.winner;
        newData.winMethod = rawData.winMethod;
    }

    // Validate basics (Now checking the MAPPED object)
    if (!newData.punchBy) {
        return res.status(400).json({ error: 'Invalid data' });
    }

    const currentData = readData();

    // Noise Filter: Ignore very weak signals
    if (parseInt(newData.force) < 50) {
        console.log("Ignored Low Force/Noise:", newData.force);
        return res.json({ success: true, message: "Ignored low force" });
    }


    // Deduping: ignore a message already stored in this match (e.g. a Flutter
    // retry after a lost response). Any stored record counts, not only the last.
    // No time-based debounce here: the ESP32 already debounces (200 ms), and a
    // 250 ms server debounce dropped real punches (journal, 12/12/2026).
    const isDuplicate = currentData.some(p =>
        p.round == newData.round &&
        p.device === newData.device &&
        p.punchBy === newData.punchBy &&
        String(p.count) === String(newData.count) &&
        p.time === newData.time &&
        String(p.force) === String(newData.force)
    );
    if (isDuplicate) {
        console.log("Ignored Duplicate (same message already stored):", newData.id);
        return res.json({ success: true, message: "Ignored duplicate" });
    }

    currentData.push(newData);

    // Keep file size manageable (optional, matching generic safety)
    if (currentData.length > 2000) {
        currentData.shift(); // Remove oldest
    }

    writeData(currentData);
    console.log('Received punch:', newData);
    res.json({ success: true });
});

// Start Server (bind ONLY to localhost)
app.listen(PORT, '127.0.0.1', () => {
    console.log(`Server running at http://127.0.0.1:${PORT}`);
});
