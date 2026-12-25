#!/usr/bin/env node
import { spawnSync } from 'node:child_process';
import { isDeepStrictEqual } from 'node:util';
import { fileURLToPath } from 'node:url';

const server = fileURLToPath(new URL('./server.mjs', import.meta.url));
const request = (id, method, params) => ({ jsonrpc: '2.0', id, method, params });
const call = (id, name, args = {}) => request(id, 'tools/call', { name, arguments: args });
const changes = { weekDays: 7, reminderMinutes: 15 };
const version = '2025-11-25';
const messages = [
  request(1, 'initialize', { protocolVersion: version, capabilities: {}, clientInfo: { name: 'kejiance-check', version: '1.0' } }),
  request(undefined, 'notifications/initialized'),
  request(2, 'tools/list'),
  call(3, 'read_settings'),
  call(4, 'propose_settings', changes),
  call(5, 'read_settings'),
  call(6, 'get_template', { role: 'student' }),
  call(7, 'get_template', { role: 'teacher' }),
];

let step = '启动电脑助手';
function check(ok) {
  if (!ok) throw new Error();
  console.log('✓ ' + step);
}

console.log('课间册电脑助手自检 · 仅使用内存中的演示设置');
try {
  const result = spawnSync(process.execPath, [server, '--demo'], {
    input: messages.map(message => JSON.stringify(message) + '\n').join(''),
    encoding: 'utf8', windowsHide: true, timeout: 10000,
  });
  check(result.status === 0 && !result.error && !result.stderr);
  step = '完成 MCP 连接';
  const replies = result.stdout.trimEnd().split('\n').map(line => JSON.parse(line));
  function receive(id) {
    const reply = replies[id - 1];
    if (reply?.id !== id || reply.jsonrpc !== '2.0' || reply.error || !reply.result || reply.result.isError) {
      throw new Error();
    }
    return reply.result;
  }
  const hello = receive(1);
  check(hello.protocolVersion === version && hello.serverInfo.name === 'kejiance');
  step = '找到读取设置、提出修改和获取模板 3 个工具';
  const names = receive(2).tools.map(tool => tool.name).sort();
  check(isDeepStrictEqual(names, ['get_template', 'propose_settings', 'read_settings']));
  step = '读取演示设置，周课表显示 5 天，课前提前 10 分钟提醒';
  const before = receive(3).structuredContent;
  check(before.weekDays === 5 && before.reminderMinutes === 10);
  step = '生成修改建议，周课表显示 7 天，课前提前 15 分钟提醒';
  const proposal = receive(4).structuredContent;
  check(proposal.status === 'demo' && proposal.applied === false && isDeepStrictEqual(proposal.changes, changes));
  step = '再次读取，确认原设置未改动';
  check(isDeepStrictEqual(receive(5).structuredContent, before));
  for (const [id, role, title, header] of [
    [6, 'student', '学生课表', '课程名称,星期,开始节,结束节,周次,教师,地点'],
    [7, 'teacher', '教师授课', '课程名称,教学班,星期,开始节,结束节,周次,地点,校区,教学任务编号'],
  ]) {
    step = '获取' + title + '模板，核对表头和填写说明';
    const template = receive(id).structuredContent;
    check(template.role === role && template.csvHeader === header &&
      template.tsvHeader === header.replaceAll(',', '\t') && template.instructions.length > 0);
  }
  if (replies.length !== 7) throw new Error();
  console.log('自检通过。未连接手机，未读取个人设置或生成文件。');
} catch {
  console.error('自检未通过。请检查「' + step + '」这一步。');
  console.error('请确认使用 Node.js 22 或 24，并将工具包完整解压到同一个文件夹后重试。');
  process.exitCode = 1;
}
