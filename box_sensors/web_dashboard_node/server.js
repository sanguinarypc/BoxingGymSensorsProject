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

// API: Get Data (Live Feed)
app.get('/api/data', (req, res) => {
    // Cache busting headers
    res.setHeader('Cache-Control', 'no-cache, no-store, must-revalidate');
    res.setHeader('Pragma', 'no-cache');
    res.setHeader('Expires', '0');

    // Clear data action
    if (req.query.action === 'clear') {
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
                    size: stat.size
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

// API: Health Check (Best Practice)
app.get('/health', (req, res) => {
    res.status(200).send('ok');
});

// API: Receive Data (from Flutter App)
app.post('/api/data', (req, res) => {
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
