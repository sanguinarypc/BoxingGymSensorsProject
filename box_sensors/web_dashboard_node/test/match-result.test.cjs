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
    return `http://127.0.0.1:${port}/api/data`;
}

test('keeps who won and how only when the phone sends a known method', { timeout: 10000 }, async (t) => {
    const url = await startServer(t);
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
