import { closeSync, constants, fstatSync, lstatSync, openSync, readSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { hasOnly, isObject, parseDocument } from './json.mjs';

const maxGrantBytes = 8192;
const maxLifetimeSeconds = 3600;
const uuid = /^[a-f\d]{8}-(?:[a-f\d]{4}-){3}[a-f\d]{12}$/i;
const fields = {
  appearance: { type: 'string', enum: ['system', 'light', 'dark'], description: '外观，跟随系统、浅色或深色' },
  weekDays: { type: 'integer', enum: [5, 7], description: '周课表显示天数' },
  weekLayout: { type: 'string', enum: ['grid', 'list'], description: '周课表布局，网格或列表' },
  courseColors: { type: 'boolean', description: '课程配色' },
  reminderMinutes: { type: 'integer', enum: [5, 10, 15, 30], description: '课前提醒提前分钟数，不改变提醒开关' },
  endReminderMinutes: { type: 'integer', enum: [0, 1, 3, 5], description: '下课提醒提前分钟数，0 表示下课时，不改变提醒开关' },
};
const groups = [
  ['appearance', 'weekDays', 'weekLayout', 'courseColors'],
  ['reminderMinutes', 'endReminderMinutes'],
];

function validValues(input, allowed) {
  return isObject(input) && Object.keys(input).length > 0 &&
    Object.entries(input).every(([name, value]) => {
      if (!Object.hasOwn(allowed, name)) return false;
      const field = fields[name];
      return field.type === 'boolean' ? typeof value === 'boolean' : field.enum.includes(value);
    });
}

function checkGrant(grant) {
  const now = Math.floor(Date.now() / 1000);
  if (!hasOnly(grant, ['format', 'sessionID', 'expiresAt', 'writable', 'settings']) ||
      grant.format !== 'kejiance.mcp.session.v1' ||
      typeof grant.sessionID !== 'string' || !uuid.test(grant.sessionID) ||
      !Number.isSafeInteger(grant.expiresAt) ||
      grant.expiresAt <= now || grant.expiresAt > now + maxLifetimeSeconds ||
      typeof grant.writable !== 'boolean' ||
      !(validValues(grant.settings, fields) || (!grant.writable && hasOnly(grant.settings, []))) ||
      !groups.every(group => {
        const provided = group.filter(key => Object.hasOwn(grant.settings, key));
        return provided.length === 0 || provided.length === group.length;
      })) throw new Error('Invalid grant');
}

function localJSON(name) {
  if (!name || name.startsWith('--') || !/\.json$/i.test(name) ||
      /^(?:[a-z][a-z0-9+.-]*:)?[\\/]{2}/i.test(name)) {
    throw new Error('Invalid JSON file argument');
  }
  const file = resolve(name);
  if (file.startsWith('\\\\') || (process.platform === 'win32' &&
      (file.slice(2).includes(':') ||
       /(?:^|[\\/])(?:con|prn|aux|nul|com\d|lpt\d)(?:[ .\\/]|$)/i.test(file)))) {
    throw new Error('Local files only');
  }
  return file;
}

function readGrant(file) {
  const before = lstatSync(file);
  if (!before.isFile() || before.nlink !== 1 || before.size < 1 || before.size > maxGrantBytes) {
    throw new Error('Invalid file');
  }
  const fd = openSync(file, constants.O_RDONLY | (constants.O_NOFOLLOW ?? 0) | (constants.O_NONBLOCK ?? 0));
  try {
    const after = fstatSync(fd);
    if (!after.isFile() || after.nlink !== 1 || before.dev !== after.dev ||
        before.ino !== after.ino || before.size !== after.size) {
      throw new Error('Grant changed');
    }
    const bytes = Buffer.alloc(after.size + 1);
    const count = readSync(fd, bytes, 0, bytes.length, 0);
    if (count !== after.size) throw new Error('Grant changed');
    return bytes.subarray(0, count);
  } finally {
    closeSync(fd);
  }
}

// Paths are fixed at process startup. Model-controlled parameters never reach fs.
export function openAccess(args) {
  let sessionFile, outFile;
  const demo = args.length === 1 && args[0] === '--demo';
  if (!demo) {
    for (let i = 0; i < args.length; i += 2) {
      if (args[i] === '--session' && !sessionFile) sessionFile = localJSON(args[i + 1]);
      else if (args[i] === '--out' && !outFile) outFile = localJSON(args[i + 1]);
      else throw new Error('Invalid arguments');
    }
  }
  if (outFile && (!sessionFile || sessionFile === outFile)) throw new Error('Invalid output');

  const bytes = sessionFile ? readGrant(sessionFile) : null;
  let grant = demo ? {
    settings: { appearance: 'system', weekDays: 5, weekLayout: 'grid', courseColors: false,
                reminderMinutes: 10, endReminderMinutes: 0 },
    writable: true,
    expiresAt: Math.floor(Date.now() / 1000) + maxLifetimeSeconds,
  } : bytes && parseDocument(bytes);
  if (sessionFile) checkGrant(grant);
  if (outFile && !grant.writable) throw new Error('Read only');
  const deadline = grant ? performance.now() + grant.expiresAt * 1000 - Date.now() : 0;

  function available() {
    if (!grant || !Object.keys(grant.settings).length) return false;
    try {
      // An already running client must not silently acquire a replacement grant.
      if (performance.now() >= deadline || Date.now() >= grant.expiresAt * 1000 ||
          (sessionFile && !bytes.equals(readGrant(sessionFile)))) grant = null;
    } catch {
      grant = null;
    }
    return grant !== null;
  }

  function list() {
    const tools = [templateTool];
    if (!available()) return tools;
    tools.push({
      name: 'read_settings',
      description: demo ? '读取本地演示设置，与手机无关。' : '读取手机导出时的授权设置快照，无法读取课表。',
      inputSchema: { type: 'object', properties: {}, additionalProperties: false },
      annotations: { readOnlyHint: true, openWorldHint: false },
    });
    if (grant.writable) tools.push({
      name: 'propose_settings',
      description: demo ? '仅在内存中演示设置变化，不生成手机提案。' :
        '按快照生成设置提案。一次提交所有想改的字段，用户须在 iPhone 核对并确认才会生效。' +
        (outFile ? '只写入预先指定的新文件，不能覆盖。' : '将返回含会话编号的可复制 JSON。'),
      inputSchema: {
        type: 'object', minProperties: 1, additionalProperties: false,
        properties: Object.fromEntries(Object.keys(grant.settings).map(key => [key, fields[key]])),
      },
      annotations: { readOnlyHint: !outFile, destructiveHint: false, openWorldHint: false },
    });
    return tools;
  }

  function call(name, params) {
    if (name === 'get_template') return template(params);
    if (name !== 'read_settings' && name !== 'propose_settings') return undefined;
    if (!available()) return undefined;
    const { settings, writable } = grant;
    if (name === 'read_settings') {
      if (!hasOnly(params, [])) return failure('读取设置无需参数。');
      return success(settings);
    }
    if (!writable) return undefined;
    if (!validValues(params, settings)) return failure('请仅填写本次授权中允许的设置和值，至少填写一项。');
    const changes = Object.fromEntries(Object.entries(params).filter(([key, value]) => settings[key] !== value));
    if (Object.keys(changes).length === 0) return success({ status: 'unchanged', applied: false, changes });
    if (demo) return success({ status: 'demo', applied: false, changes });
    const proposal = JSON.stringify({ format: 'kejiance.mcp.proposal.v1', sessionID: grant.sessionID, changes });
    if (outFile) {
      try {
        // Exclusive create refuses both existing files and dangling symbolic links.
        writeFileSync(outFile, proposal, { encoding: 'utf8', flag: 'wx', mode: 0o600 });
      } catch {
        return failure('未能新建提案文件。请检查输出目录，选择未使用的文件名并重启服务。');
      }
    }
    return success({
      status: 'needs_review', applied: false, delivery: outFile ? 'file' : 'copy', changes,
      message: (outFile ? '将提案文件传到 iPhone。' :
        '请将下方完整 JSON 另存为 .json 文件导入，或复制后在课间册中点「粘贴建议 JSON」。') +
        '请在 iPhone 的课间册中核对并确认，当前设置尚未更改。',
    }, outFile ? undefined : proposal);
  }
  return { list, call };
}

const templateTool = {
  name: 'get_template',
  description: '返回学生课表或教师授课的空白 CSV、TSV 表头和填写方法，不访问个人课程。',
  inputSchema: {
    type: 'object', required: ['role'], additionalProperties: false,
    properties: { role: { type: 'string', enum: ['student', 'teacher'] } },
  },
  annotations: { readOnlyHint: true, openWorldHint: false },
};

function template(params) {
  if (!hasOnly(params, ['role']) || !['student', 'teacher'].includes(params.role)) {
    return failure('role 只能填写 student 或 teacher。');
  }
  const teaching = params.role === 'teacher';
  const columns = teaching ?
    ['课程名称', '教学班', '星期', '开始节', '结束节', '周次', '地点', '校区', '教学任务编号'] :
    ['课程名称', '星期', '开始节', '结束节', '周次', '教师', '地点'];
  const data = {
    role: params.role, csvHeader: columns.join(','), tsvHeader: columns.join('\t'),
    instructions: [
      '选择一种表头保留为第一行，从第二行开始填写，每个上课时段占一行。',
      teaching ? '前七列必填，合班请用 / 分隔。校区和教学任务编号可留空。' : '前五列必填，教师和地点可留空。',
      '星期填周一至周日或 1 至 7。开始节、结束节各填 1 至 20 的一个节号，结束节不能早于开始节。单节课两列填同一个数。',
      '将周次列设为文本，按学期范围填写每周、单周、双周、1-16、1-8周（单）或 1、3、5。',
      '表格中保留空列，使用纯文本，避免公式。可将制表符表头粘贴到 Excel 后填写，或另存为 UTF-8 CSV 或 TSV。',
      '在课间册对应身份的导入页选择填好的 .xlsx、.csv 或 .tsv 文件，预览并确认。',
    ],
  };
  return {
    isError: false, structuredContent: data,
    content: [{ type: 'text', text: data.tsvHeader }, { type: 'text', text: data.instructions.join('\n') }],
  };
}

function success(structuredContent, copyText) {
  const content = [{ type: 'text', text: JSON.stringify(structuredContent) }];
  if (copyText) content.push({ type: 'text', text: copyText });
  return { content, structuredContent, isError: false };
}

function failure(text) {
  return { isError: true, content: [{ type: 'text', text }] };
}
