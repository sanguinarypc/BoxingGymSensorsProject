const assert = require('node:assert/strict');
const { spawn } = require('node:child_process');
const fs = require('node:fs');
const net = require('node:net');
const os = require('node:os');
const path = require('node:path');
const { test } = require('node:test');

// server.js keeps its data in ../data, so run a copy of it in a temporary folder:
// the real matches are never touched.
const root = process.env.DASHBOARD_TEST_ROOT || path.join(__dirname, '..');

async function startServer(t) {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'dashboard-'));
    fs.mkdirSync(path.join(dir, 'web'));
    fs.copyFileSync(path.join(root, 'server.js'), path.join(dir, 'web', 'server.js'));
    const port = await new Promise((resolve) => {
        const probe = net.createServer().listen(0, '127.0.0.1', () => {
            const free = probe.address().port;
            probe.close(() => resolve(free));
        });
    });
    const child = spawn(process.execPath, ['server.js'], {
        cwd: path.join(dir, 'web'),
        env: { ...process.env, PORT: port, NODE_PATH: path.join(root, 'node_modules') },
        stdio: ['ignore', 'pipe', 'inherit']
    });
    t.after(async () => {
        child.kill();
        await new Promise((resolve) => child.once('exit', resolve));
        fs.rmSync(dir, { recursive: true, force: true });
    });
    await new Promise((resolve) => child.stdout.once('data', resolve));
    return { url: `http://127.0.0.1:${port}/api/data`, dir };
}

test('keeps who won and how only when the phone sends a known method', { timeout: 10000 }, async (t) => {
    const { url } = await startServer(t);
    const post = async (extra) => {
        const response = await fetch(url, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({
                deviceStr: 'System', oppositeDevice: 'System', punchCount: '0',
                timestamp: '00:01:28', sensorValue: 'MatchEnd', ...extra
            })
        });
        assert.equal(response.status, 200);
        return (await (await fetch(url)).json())[0];
    };

    const knockout = await post({ roundId: 1, winner: 'BlueBoxer', winMethod: 'KO' });
    assert.equal(knockout.winner, 'BlueBoxer');
    assert.equal(knockout.winMethod, 'KO');

    const nobody = await post({ roundId: 2, winner: '', winMethod: 'DKO' });
    assert.equal(nobody.winner, '');
    assert.equal(nobody.winMethod, 'DKO');

    const walkover = await post({ roundId: 1, timestamp: '00:00:00', winner: 'RedBoxer', winMethod: 'WO' });
    assert.equal(walkover.winner, 'RedBoxer');
    assert.equal(walkover.winMethod, 'WO');

    // A match that ends by itself, and older versions of the app: stored as before.
    const normal = await post({ roundId: 3 });
    assert.deepEqual(Object.keys(normal),
        ['id', 'device', 'punchBy', 'count', 'time', 'force', 'round', 'receivedAt']);

    const unknown = await post({ roundId: 4, winner: '<b>x</b>', winMethod: 'constructor' });
    assert.equal('winner' in unknown, false);
    const badName = await post({ roundId: 5, winner: '<b>x</b>', winMethod: 'KO' });
    assert.equal('winner' in badName, false);
});

test('the history list tells who won, how, and the punches', { timeout: 10000 }, async (t) => {
    const { url, dir } = await startServer(t);
    const history = path.join(dir, 'data', 'history');
    const results = async () => (await (await fetch(url.replace('/data', '/history'))).json())
        .map((file) => file.result);
    const post = (body) => fetch(url, {
        method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body)
    });
    const end = (extra) => post({
        deviceStr: 'System', oppositeDevice: 'System', punchCount: '0',
        timestamp: '00:00:00', sensorValue: 'MatchEnd', roundId: 1, ...extra
    });
    const punch = (by, count) => post({
        deviceStr: 'x', oppositeDevice: by, punchCount: `${count}`,
        timestamp: `00:01:0${count}`, sensorValue: '900', roundId: 1
    });
    // Archives the match, checks its result, and removes the file.
    const archived = async () => {
        const first = (await (await fetch(url)).json()).pop().receivedAt; // Newest first.
        await fetch(`${url}?action=clear`);
        const [{ startedAt, ...result }, ...others] = await results();
        assert.equal(others.length, 0);
        assert.equal(startedAt, first); // When it was played, not when it was archived.
        for (const f of fs.readdirSync(history)) fs.unlinkSync(path.join(history, f));
        return result;
    };

    // Never played: 0-0, but it has a winner.
    await end({ winner: 'RedBoxer', winMethod: 'WO' });
    assert.deepEqual(await archived(),
        { ended: true, winner: 'RedBoxer', winMethod: 'WO', blue: 0, red: 0 });

    await punch('BlueBoxer', 1);
    await punch('RedBoxer', 1);
    await punch('RedBoxer', 2);
    await end({ winner: 'BlueBoxer', winMethod: 'KO' });
    assert.deepEqual(await archived(),
        { ended: true, winner: 'BlueBoxer', winMethod: 'KO', blue: 1, red: 2 });

    // Older matches have no winner stored; the page finds it from the punches.
    await punch('RedBoxer', 1);
    await end({});
    assert.deepEqual(await archived(), { ended: true, blue: 0, red: 1 });

    await punch('BlueBoxer', 1);
    assert.deepEqual(await archived(), { ended: false, blue: 1, red: 0 });

    // A broken file does not hide the other matches.
    fs.writeFileSync(path.join(history, 'match_broken.json'), '{');
    assert.deepEqual(await results(), [null]);
});

test('with a key file, everyone reads but only the right key writes', { timeout: 10000 }, async (t) => {
    const { url, dir } = await startServer(t);
    const keyFile = path.join(dir, 'data', 'dashboard.key');
    const send = (key) => fetch(url, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', ...(key && { 'X-Dashboard-Key': key }) },
        body: JSON.stringify({
            deviceStr: 'x', oppositeDevice: 'BlueBoxer', punchCount: '1',
            timestamp: '00:01:00', sensorValue: '900', roundId: 1
        })
    });
    const clear = (key) => fetch(`${url}?action=clear`, { headers: key ? { 'X-Dashboard-Key': key } : {} });
    const punches = async () => (await (await fetch(url)).json()).length;
    const check = async (key) => (await fetch(url.replace('/data', '/key'),
        { headers: key ? { 'X-Dashboard-Key': key } : {} })).json();

    // No key file: as before.
    assert.deepEqual(await check(), { required: false, valid: true });
    assert.equal((await send()).status, 200);
    assert.equal(await punches(), 1);

    // The key works at once, without a restart. A line end in the file is fine.
    fs.writeFileSync(keyFile, 'test-key-1\n');
    for (const wrong of [undefined, 'wrong', 'test-key-1x', 'TEST-KEY-1']) {
        assert.equal((await send(wrong)).status, 401);
        assert.equal((await clear(wrong)).status, 401);
        assert.deepEqual(await check(wrong), { required: true, valid: false });
    }
    assert.equal(await punches(), 1); // Nothing was added or cleared, and reading is free.
    assert.equal((await fetch(url.replace('/data', '/history'))).status, 200);
    assert.deepEqual(await check('test-key-1'), { required: true, valid: true });
    assert.equal((await clear('test-key-1')).status, 200);
    assert.equal(await punches(), 0);
    assert.equal((await send('test-key-1')).status, 200);
    assert.equal(await punches(), 1);

    // A changed key replaces the old one.
    fs.writeFileSync(keyFile, 'test-key-2');
    assert.equal((await send('test-key-1')).status, 401);

    // An empty file, or one that cannot be read, must not open the dashboard.
    fs.writeFileSync(keyFile, '');
    assert.equal((await clear()).status, 401);
    fs.unlinkSync(keyFile);
    fs.mkdirSync(keyFile);
    assert.equal((await clear('test-key-1')).status, 401);
});

test('a changed result goes to the right match and changes nothing else', { timeout: 10000 }, async (t) => {
    const { url, dir } = await startServer(t);
    const dataDir = path.join(dir, 'data');
    const start = Date.parse('2026-12-19T18:11:04Z');
    const row = (at, by, force, extra) => ({
        id: `${at}`, device: 'x', punchBy: by, count: '1', time: '00:01:00',
        force, round: 1, receivedAt: new Date(at).toISOString(), ...extra
    });
    const match = (at, ...rows) => [row(at, 'System', 'RoundStart'), row(at + 1000, 'BlueBoxer', '900'), ...rows];
    const files = {
        'history/match_a.json': match(start - 180000, row(start - 120000, 'System', 'MatchEnd')),
        'history/match_b.json': match(start + 1000, row(start + 60000, 'System', 'MatchEnd', { winner: 'BlueBoxer', winMethod: 'KO' })),
        'history/match_c.json': match(start + 300000), // Its MatchEnd never came.
        'data.json': match(start + 600000, row(start + 660000, 'System', 'MatchEnd'))
    };
    const file = (name) => path.join(dataDir, name);
    const read = (name) => JSON.parse(fs.readFileSync(file(name), 'utf8'));
    for (const [name, rows] of Object.entries(files)) {
        fs.writeFileSync(file(name), JSON.stringify(rows));
        fs.utimesSync(file(name), 1700000000, 1700000000);
    }
    fs.writeFileSync(file('history/match_broken.json'), '{');
    const list = async () => (await fetch(url.replace('/data', '/history'))).json();
    const before = await list(); // Also fills the server's memory of the results.

    const change = async (body, key) => (await fetch(url.replace('/data', '/result'), {
        method: 'POST', headers: { 'Content-Type': 'application/json', ...(key && { 'X-Dashboard-Key': key }) },
        body: JSON.stringify({ startedAt: start, blue: 1, red: 0, winner: 'RedBoxer', winMethod: 'DSQ', ...body })
    })).status;

    // Refused: nothing changes.
    for (const wrong of [{ winner: 'Nobody' }, { winMethod: 'X' }, { winMethod: null }, { startedAt: '1' }, { blue: null }]) {
        assert.equal(await change(wrong), 400);
    }
    assert.equal(await change({ startedAt: start - 90000 }), 404); // Played with no dashboard.
    assert.equal(await change({ blue: 0 }), 404); // The dashboard never has more punches than the phone.
    fs.writeFileSync(file('dashboard.key'), 'test-key-1');
    assert.equal(await change({}), 401);
    assert.equal(await change({}, 'wrong'), 401);
    for (const [name, rows] of Object.entries(files)) assert.deepEqual(read(name), rows);

    // An archived match: only its winner and method change, and the list keeps its order and dates.
    assert.equal(await change({}, 'test-key-1'), 200);
    files['history/match_b.json'][2].winner = 'RedBoxer';
    files['history/match_b.json'][2].winMethod = 'DSQ';
    for (const [name, rows] of Object.entries(files)) assert.deepEqual(read(name), rows);
    const after = await list();
    assert.deepEqual(after.map(({ filename, time }) => [filename, time]), before.map(({ filename, time }) => [filename, time]));
    const b = after.find((f) => f.filename === 'match_b.json').result;
    assert.deepEqual([b.winner, b.winMethod, b.blue, b.startedAt], ['RedBoxer', 'DSQ', 1, files['history/match_b.json'][0].receivedAt]);

    // Nobody won, in a match without a MatchEnd: it gets one.
    assert.equal(await change({ startedAt: start + 300000, winner: '', winMethod: 'NC' }, 'test-key-1'), 200);
    const c = read('history/match_c.json');
    assert.equal(c.length, 3);
    assert.deepEqual([c[2].force, c[2].winner, c[2].winMethod], ['MatchEnd', '', 'NC']);

    // The match still on the main screen.
    assert.equal(await change({ startedAt: start + 600000 }, 'test-key-1'), 200);
    assert.equal(read('data.json')[2].winMethod, 'DSQ');
    assert.deepEqual(fs.readdirSync(dataDir, { recursive: true }).filter((f) => f.endsWith('.tmp')), []);
});
