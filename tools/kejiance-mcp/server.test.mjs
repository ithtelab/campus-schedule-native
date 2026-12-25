import test from 'node:test';
import assert from 'node:assert/strict';
import { spawn, spawnSync } from 'node:child_process';
import { once } from 'node:events';
import { existsSync, linkSync, mkdirSync, mkdtempSync, readFileSync, readdirSync,
  rmSync, statSync, symlinkSync, unlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { basename, dirname, join, resolve } from 'node:path';
import { createInterface } from 'node:readline';
import { fileURLToPath } from 'node:url';
import { openAccess } from './access.mjs';

const server = fileURLToPath(new URL('./server.mjs', import.meta.url));
const version = 'io.modelcontextprotocol/protocolVersion';
const caps = 'io.modelcontextprotocol/clientCapabilities';
const meta = { [version]: '2026-07-28', [caps]: {} };
const display = { appearance: 'system', weekDays: 5, weekLayout: 'grid', courseColors: false };
const reminders = { reminderMinutes: 10, endReminderMinutes: 0 };
const full = { ...display, ...reminders };
const sessionID = 'DaD9B5F3-A68f-4a9a-8505-a070d7dBDFe1';
const now = () => Math.floor(Date.now() / 1000);
const grant = attrs => ({
  format: 'kejiance.mcp.session.v1', sessionID, expiresAt: now() + 1800,
  writable: true, settings: full, ...attrs,
});

function fixture(t, attributes) {
  const root = resolve(tmpdir());
  const dir = mkdtempSync(join(root, 'kejiance-测试 临时-'));
  t.after(() => {
    assert.equal(dirname(dir), root);
    assert.ok(basename(dir).startsWith('kejiance-测试 临时-'));
    rmSync(dir, { recursive: true, force: true });
  });
  const session = join(dir, '本地授权.json');
  const out = join(dir, '我的提案.json');
  writeFileSync(session, JSON.stringify(grant(attributes)));
  return { dir, session, out, args: ['--session', session, '--out', out] };
}

const rpc = (id, method, params) => ({ jsonrpc: '2.0', id, method, params });
const request = (id, method, params) => rpc(id, method, { _meta: meta, ...params });
const call = (id, name, args) => request(id, 'tools/call', { name, arguments: args });
const propose = (id, changes) => call(id, 'propose_settings', changes);
const list = request(1, 'tools/list');
const read = call(2, 'read_settings');
const names = reply => reply.result.tools.map(tool => tool.name);
const line = object => JSON.stringify(object) + '\n';
const initialize = protocolVersion => rpc(1, 'initialize', {
  protocolVersion, capabilities: {}, clientInfo: { name: '本地验证', version: '1.0' },
});

function run(args, messages, expectedCode = 0) {
  const input = Array.isArray(messages) ? messages.map(line).join('') : messages;
  const child = spawnSync(process.execPath, [server, ...args], {
    input, encoding: 'utf8', timeout: 10000, windowsHide: true,
  });
  assert.ifError(child.error);
  assert.equal(child.status, expectedCode);
  assert.ok(!child.stderr.includes(sessionID) && !child.stderr.includes('本地授权.json'));
  if (expectedCode) {
    assert.equal(child.stdout, '');
    assert.match(child.stderr, /^无法启动。[^\\\n]+\n$/);
    return [];
  }
  assert.equal(child.stderr, '');
  if (child.stdout === '') return [];
  assert.ok(child.stdout.endsWith('\n'));
  return child.stdout.slice(0, -1).split('\n').map(raw => {
    const response = JSON.parse(raw);
    assert.equal(response.jsonrpc, '2.0');
    return response;
  });
}

test('initialize, silent initialized notification and ping work with legacy clients', () => {
  for (const revision of ['2025-03-26', '2025-06-18', '2025-11-25', 'unknown']) {
    const replies = run([], [
      initialize(revision), rpc(2, 'tools/list'), rpc(undefined, 'notifications/initialized'),
      rpc(3, 'ping'), rpc(4, 'tools/list'), rpc(5, 'tools/call', { name: 'get_template', arguments: { role: 'student' } }),
      rpc(6, 'unexpected'), rpc(undefined, 'notifications/cancelled', { requestId: 5 }),
    ]);
    assert.deepEqual(replies.map(item => item.id), [1, 2, 3, 4, 5, 6]);
    assert.equal(replies[0].result.protocolVersion, revision === 'unknown' ? '2025-11-25' : revision);
    assert.deepEqual(replies[0].result.capabilities, { tools: {} });
    assert.equal(replies[1].error.code, -32602);
    assert.deepEqual(replies[2].result, {});
    assert.deepEqual(names(replies[3]), ['get_template']);
    assert.equal(replies[4].result.isError, false);
    assert.equal(replies[5].error.code, -32601);
  }
});

test('2026 discovery is optional, stateless and private, malformed metadata is rejected', () => {
  const [inline, discover, unsupported, noCaps, noVersion, ping] = run([], [
    list, request('发现', 'server/discover'),
    request(3, 'server/discover', { _meta: { ...meta, [version]: '2099-01-01' } }),
    request(4, 'tools/list', { _meta: { [version]: meta[version] } }),
    rpc(5, 'server/discover'), request(6, 'ping'),
  ]);
  assert.equal(discover.id, '发现');
  assert.deepEqual(names(inline), ['get_template']);
  for (const reply of [inline, discover]) {
    assert.equal(reply.result.resultType, 'complete');
    assert.equal(reply.result.cacheScope, 'private');
    assert.equal(reply.result.ttlMs, 0);
    assert.equal(reply.result._meta['io.modelcontextprotocol/serverInfo'].name, 'kejiance');
  }
  assert.equal(unsupported.error.code, -32022);
  assert.equal(unsupported.error.data.requested, '2099-01-01');
  assert.deepEqual(unsupported.error.data.supported, discover.result.supportedVersions);
  assert.equal(noCaps.error.code, -32602);
  assert.equal(noVersion.error.code, -32602);
  assert.equal(ping.result.resultType, 'complete');
});

test('no grant offers just the two blank templates, with exact Swift headers', () => {
  const [student, teacher, denied, forbidden, invalid, extra, noArgs] = run([], [
    call(1, 'get_template', { role: 'student' }), call(2, 'get_template', { role: 'teacher' }),
    read, propose(4, { weekDays: 7 }), call(5, 'get_template', { role: 'admin' }),
    call(6, 'get_template', { role: 'student', path: 'ignored.json' }), call(7, 'get_template'),
  ]);
  for (const [reply, header] of [
    [student, '课程名称,星期,开始节,结束节,周次,教师,地点'],
    [teacher, '课程名称,教学班,星期,开始节,结束节,周次,地点,校区,教学任务编号'],
  ]) {
    assert.equal(reply.result.structuredContent.csvHeader, header);
    const tabbed = header.replaceAll(',', '\t');
    assert.equal(reply.result.structuredContent.tsvHeader, tabbed);
    assert.deepEqual(reply.result.content[0], { type: 'text', text: tabbed });
    assert.match(reply.result.content[1].text, /UTF-8/);
    assert.match(reply.result.content[1].text, /1 至 20/);
    assert.match(reply.result.content[1].text, /1-8周（单）/);
    assert.match(reply.result.content[1].text, /\.xlsx、\.csv 或 \.tsv/);
  }
  assert.match(student.result.content[1].text, /前五列必填，教师和地点可留空/);
  assert.match(teacher.result.content[1].text, /前七列必填/);
  for (const response of [denied, forbidden]) assert.equal(response.error.code, -32602);
  for (const response of [invalid, extra, noArgs]) assert.equal(response.result.isError, true);
});

test('demo is explicit, memory-only, and cannot be used to obtain a phone proposal', () => {
  const [tools, original, edit, after] = run(['--demo'], [list, read, propose(3, { weekDays: 7 }), { ...read, id: 4 }]);
  assert.deepEqual(names(tools), ['get_template', 'read_settings', 'propose_settings']);
  assert.deepEqual(original.result.structuredContent, full);
  assert.deepEqual(edit.result.structuredContent, { status: 'demo', applied: false, changes: { weekDays: 7 } });
  assert.ok(!JSON.stringify(edit).includes('sessionID'));
  assert.deepEqual(original.result, after.result);
});

test('real UTF-8 paths and mixed case session ID round trip, with no ID or path disclosed', t => {
  const { args, out, dir, session } = fixture(t);
  const source = readFileSync(session);
  const changes = { appearance: 'dark', weekDays: 7, courseColors: true, reminderMinutes: 15, endReminderMinutes: 1 };
  const replies = run(args, [
    list, read, propose(3, { ...changes, weekLayout: 'grid' }), propose(4, { weekDays: 7 }), { ...read, id: 5 },
  ]);
  assert.deepEqual(replies[1].result.structuredContent, full);
  assert.deepEqual(JSON.parse(replies[1].result.content[0].text), full);
  assert.equal(replies[2].result.structuredContent.status, 'needs_review');
  assert.equal(replies[2].result.structuredContent.applied, false);
  assert.equal(replies[2].result.structuredContent.delivery, 'file');
  assert.equal(replies[3].result.isError, true);
  assert.deepEqual(replies[1].result, replies[4].result);
  for (const forbidden of [sessionID, basename(dir), basename(out), basename(session)]) {
    assert.ok(!JSON.stringify(replies).includes(forbidden));
  }
  assert.deepEqual(JSON.parse(readFileSync(out, 'utf8')), { format: 'kejiance.mcp.proposal.v1', sessionID, changes });
  assert.equal(readdirSync(dir).length, 2);
  assert.deepEqual(readFileSync(session), source);
  if (process.platform !== 'win32') assert.equal(statSync(out).mode & 0o077, 0);
});

test('read-only and group permissions restrict discovery, reads and edits', t => {
  const { args, session, out } = fixture(t, { settings: display, writable: false });
  const [available, snapshot, denied] = run(['--session', session], [list, read, propose(3, { weekDays: 7 })]);
  assert.deepEqual(names(available), ['get_template', 'read_settings']);
  assert.deepEqual(snapshot.result.structuredContent, display);
  assert.equal(denied.error.code, -32602);
  run(args, [], 2);
  writeFileSync(session, JSON.stringify(grant({ settings: reminders })));
  const [restricted, values, escalation, ineffective] = run(args, [
    list, read, propose(3, { weekDays: 7, reminderMinutes: 15 }), propose(4, reminders),
  ]);
  const schema = restricted.result.tools.find(tool => tool.name === 'propose_settings').inputSchema;
  assert.equal(schema.additionalProperties, false);
  assert.deepEqual(Object.keys(schema.properties), Object.keys(reminders));
  assert.deepEqual(values.result.structuredContent, reminders);
  assert.equal(escalation.result.isError, true);
  assert.equal(ineffective.result.structuredContent.status, 'unchanged');
  assert.ok(!existsSync(out));
});

test('an empty read-only grant allows templates only, even if called directly', t => {
  const { session, args } = fixture(t, { settings: {}, writable: false });
  const [available, deniedRead, deniedEdit, template] = run(['--session', session], [
    list, read, propose(3, { weekDays: 7 }), call(4, 'get_template', { role: 'student' }),
  ]);
  assert.deepEqual(names(available), ['get_template']);
  assert.equal(deniedRead.error.code, -32602);
  assert.equal(deniedEdit.error.code, -32602);
  assert.equal(template.result.isError, false);
  run(args, [], 2);
  writeFileSync(session, JSON.stringify(grant({ settings: {}, writable: true })));
  run(['--session', session], [], 2);
});

test('zero signals the end of class, leaving reminder switches alone', t => {
  const { args, out } = fixture(t, { settings: { ...reminders, endReminderMinutes: 3 } });
  const [available, change] = run(args, [list, propose(2, { endReminderMinutes: 0 })]);
  const properties = available.result.tools.find(tool => tool.name === 'propose_settings').inputSchema.properties;
  assert.match(properties.endReminderMinutes.description, /0 表示下课时，不改变提醒开关/);
  assert.equal(change.result.structuredContent.applied, false);
  assert.deepEqual(JSON.parse(readFileSync(out, 'utf8')).changes, { endReminderMinutes: 0 });
});

test('without --out only the separate copy block contains the proposal and ID', t => {
  const { session, dir } = fixture(t, { settings: display });
  const [noChange, reply] = run(['--session', session], [
    propose(1, display), propose(2, { appearance: 'system', weekLayout: 'list' }),
  ]);
  const result = reply.result;
  assert.ok(!JSON.stringify(noChange).includes(sessionID));
  assert.equal(result.structuredContent.delivery, 'copy');
  assert.equal(result.content.length, 2);
  assert.ok(!result.content[0].text.includes(sessionID));
  assert.match(result.content[0].text, /粘贴建议 JSON/);
  assert.ok(!JSON.stringify(result.structuredContent).includes(sessionID));
  assert.deepEqual(JSON.parse(result.content[1].text), {
    format: 'kejiance.mcp.proposal.v1', sessionID, changes: { weekLayout: 'list' },
  });
  assert.deepEqual(readdirSync(dir), [basename(session)]);
});

test('no user-controlled paths, unknown tools, untyped values, or write-through notifications', t => {
  const { args, out, dir } = fixture(t);
  const path = join(dir, '模型指定.json');
  const invalid = [
    {}, { weekDays: '7' }, { weekDays: 6 }, { courseColors: 1 }, { weekLayout: [] }, { appearance: 'blue' },
    { reminderMinutes: 1 }, { endReminderMinutes: 30 }, { weekDays: 7, path }, { sessionID, weekDays: 7 },
    { changes: { weekDays: 7 } }, { constructor: {} }, JSON.parse('{"__proto__":{"writable":true}}'),
  ];
  const replies = run(args, [
    propose(undefined, { weekDays: 7 }), ...invalid.map((input, index) => propose(index, input)),
    call(100, 'read_settings', { path }), call(101, 'write_file', { path }),
    request(102, 'tools/call', { name: 'propose_settings', arguments: { weekDays: 7 }, out: path }),
    call(103, 'propose_settings', null), call(104, 'propose_settings', ['x']),
  ]);
  assert.equal(replies.length, invalid.length + 5);
  for (const reply of replies.slice(0, -4)) assert.equal(reply.result.isError, true);
  for (const reply of replies.slice(-4)) assert.equal(reply.error.code, -32602);
  assert.ok(!JSON.stringify(replies).includes(basename(path)));
  assert.ok(!existsSync(path) && !existsSync(out));
});

test('expired, extended, malformed or incomplete grants fail closed at startup', t => {
  const { args, session, out } = fixture(t);
  const valid = JSON.stringify(grant());
  const bad = [
    ...[{ expiresAt: now() }, { expiresAt: now() + 3700 }, { expiresAt: now() + 30.5 },
      { format: 'other' }, { sessionID: 'broken' }, { writable: 'yes' }, { cookie: 'omitted' },
      { settings: {} }, { settings: { weekDays: 5 } }, { settings: { ...display, reminderMinutes: 10 } },
      { settings: { ...full, appearance: 1 } }, { settings: { ...full, unknown: 'x' } },
    ].map(attrs => JSON.stringify(grant(attrs))),
    valid.replace('"writable":true', '"writ\\u0061ble":false,"writable":true'),
    '{', ' '.repeat(8192) + valid, Buffer.concat([Buffer.from(valid), Buffer.of(0xff)]),
  ];
  for (const bytes of bad) {
    writeFileSync(session, bytes);
    run(args, [list], 2);
  }
  assert.ok(!existsSync(out));
});

test('invalid startup options, missing paths and output collisions never overwrite a file', t => {
  const { session, out, dir } = fixture(t);
  const source = readFileSync(session);
  for (const args of [
    ['--session'], ['--session', out], ['--session', session, '--out', session],
    ['--session', session, '--session', session], ['--demo', '--out', out], ['--out', out],
    ['--session', session, '--out', 'https://example.invalid/out.json'],
    ['--session', session, '--out', '\\\\host\\share\\out.json'],
  ]) run(args, [], 2);
  assert.deepEqual(readFileSync(session), source);
  mkdirSync(join(dir, 'directory.json'));
  run(['--session', join(dir, 'directory.json')], [], 2);
  writeFileSync(out, '请保留');
  const [blocked] = run(['--session', session, '--out', out], [propose(1, { weekDays: 7 })]);
  assert.equal(blocked.result.isError, true);
  assert.equal(readFileSync(out, 'utf8'), '请保留');
});

test('linked files cannot expose a grant or redirect proposal creation', t => {
  const { session, out, dir, args } = fixture(t);
  const link = join(dir, '链接.json');
  const target = join(dir, '目标.json');
  writeFileSync(target, '不得更改');
  if (process.platform === 'win32') {
    // Hard links work without Windows Developer Mode or elevated privileges.
    linkSync(session, link);
    linkSync(target, out);
  } else {
    symlinkSync(session, link);
    symlinkSync(target, out);
  }
  run(['--session', link], [], 2);
  unlinkSync(link);
  const [blocked] = run(args, [propose(1, { weekDays: 7 })]);
  assert.equal(blocked.result.isError, true);
  assert.equal(readFileSync(target, 'utf8'), '不得更改');
});

test('an open connection loses settings access at expiry and cannot regain it by clock rollback', t => {
  const { args, out } = fixture(t, { expiresAt: now() + 10 });
  const saved = Date.now();
  t.mock.method(Date, 'now', () => saved);
  const access = openAccess(args);
  assert.deepEqual(access.call('read_settings', {}).structuredContent, full);
  Date.now.mock.mockImplementation(() => saved + 10000);
  assert.equal(access.call('propose_settings', { weekDays: 7 }), undefined);
  Date.now.mock.mockImplementation(() => saved);
  assert.deepEqual(access.list().map(tool => tool.name), ['get_template']);
  assert.ok(!existsSync(out));
});

test('a live client cannot silently change grants, even when the original file is restored', { timeout: 10000 }, async t => {
  const { args, session, out } = fixture(t, { settings: display });
  const source = readFileSync(session);
  const child = spawn(process.execPath, [server, ...args], { windowsHide: true });
  t.after(() => { if (child.exitCode === null) child.kill(); });
  let stderr = '';
  child.stderr.on('data', chunk => { stderr += chunk; });
  const lines = createInterface({ input: child.stdout })[Symbol.asyncIterator]();
  const send = async message => {
    const bytes = Buffer.from(line(message));
    const offset = bytes.indexOf(Buffer.from('授')) + 1;
    child.stdin.write(bytes.subarray(0, offset));
    child.stdin.write(bytes.subarray(offset));
    return JSON.parse((await lines.next()).value);
  };
  assert.deepEqual((await send({ ...read, id: '授权' })).result.structuredContent, display);
  writeFileSync(session, JSON.stringify(grant()));
  assert.equal((await send(propose(2, { reminderMinutes: 30 }))).error.code, -32602);
  writeFileSync(session, source);
  assert.equal((await send({ ...read, id: 3 })).error.code, -32602);
  unlinkSync(session);
  assert.deepEqual(names(await send({ ...list, id: 4 })), ['get_template']);
  const closed = once(child, 'close');
  child.stdin.end();
  assert.equal((await closed)[0], 0);
  assert.equal(stderr, '');
  assert.ok(!existsSync(out));
});

test('strict byte framing rejects duplicate keys, extra depth, malformed UTF-8, oversized and truncated requests', t => {
  const { args, out } = fixture(t);
  const edit = line(propose(7, { weekDays: 7 }));
  const bytes = Buffer.concat([
    Buffer.from('{\n'), Buffer.of(0xff, 10),
    Buffer.from(edit.replace('"weekDays":7', '"weekD\\u0061ys":5,"weekDays":7')),
    Buffer.from('['.repeat(33) + ']'.repeat(33) + '\n'),
    Buffer.from(' '.repeat(65537) + edit), Buffer.from('[]\n'),
    Buffer.from(line(list).replace('\n', '\r\n')), Buffer.from(edit.trimEnd()),
  ]);
  const replies = run(args, bytes);
  assert.deepEqual(replies.map(reply => reply.error?.code), [-32700, -32700, -32700, -32700, -32700, -32600, undefined, -32700]);
  assert.equal(names(replies[6]).length, 3);
  assert.ok(!existsSync(out));
});
