#!/usr/bin/env node
import { once } from 'node:events';
import { openAccess } from './access.mjs';
import { hasOnly, isObject, parseDocument } from './json.mjs';

const latest = '2026-07-28';
const legacyVersions = ['2025-11-25', '2025-06-18', '2025-03-26'];
const supportedVersions = [latest, ...legacyVersions];
const versionKey = 'io.modelcontextprotocol/protocolVersion';
const capabilitiesKey = 'io.modelcontextprotocol/clientCapabilities';
const clientKey = 'io.modelcontextprotocol/clientInfo';
const serverInfo = { name: 'kejiance', version: '1.0' };
const identity = {
  capabilities: { tools: {} },
  instructions: '课间册本地工具只提供空白模板及授权设置快照。提案须用户在手机上核对并确认，不能直接改动手机。',
};
const noCache = { ttlMs: 0, cacheScope: 'private' };
const maxFrame = 64 * 1024;

function rpcError(id, code, message, data) {
  return { jsonrpc: '2.0', id, error: { code, message, data } };
}
function validClient(info) {
  return isObject(info) && typeof info.name === 'string' && typeof info.version === 'string';
}

function connection(access) {
  let stage = 'new';
  return request => {
    if (!isObject(request) || request.jsonrpc !== '2.0' || typeof request.method !== 'string') {
      return rpcError(null, -32600, 'Invalid request');
    }
    const { id, method, params = {} } = request;
    if (id !== undefined && typeof id !== 'string' && !Number.isSafeInteger(id)) {
      return rpcError(null, -32600, 'Invalid request');
    }
    if (!hasOnly(request, ['jsonrpc', 'id', 'method', 'params'])) {
      return id === undefined ? null : rpcError(id, -32600, 'Invalid request');
    }
    const invalid = () => rpcError(id, -32602, 'Invalid params');
    const missing = () => rpcError(id, -32601, 'Method not found');
    // Never run a tool on a notification, even when its method looks like a request.
    if (id === undefined) {
      if (stage === 'waiting' && method === 'notifications/initialized' &&
          hasOnly(params, ['_meta']) && (params._meta === undefined || isObject(params._meta))) {
        stage = 'ready';
      }
      return null;
    }
    if (!isObject(params) || (params._meta !== undefined && !isObject(params._meta))) return invalid();
    const meta = params._meta ?? {};
    const modern = method === 'server/discover' || Object.hasOwn(meta, versionKey) ||
      Object.hasOwn(meta, capabilitiesKey) || Object.hasOwn(meta, clientKey);
    if (modern) {
      const requested = meta[versionKey];
      if (typeof requested !== 'string' || requested.length > 32) return invalid();
      if (requested !== latest) {
        return rpcError(id, -32022, 'Unsupported protocol version', { supported: supportedVersions, requested });
      }
      if (!isObject(meta[capabilitiesKey]) || (meta[clientKey] !== undefined && !validClient(meta[clientKey]))) {
        return invalid();
      }
    } else if (method !== 'initialize' && method !== 'ping' && stage !== 'ready') {
      return invalid();
    }

    const ok = value => ({
      jsonrpc: '2.0', id,
      result: modern ? {
        resultType: 'complete', _meta: { 'io.modelcontextprotocol/serverInfo': serverInfo }, ...value,
      } : value,
    });
    switch (method) {
      case 'server/discover':
        if (!hasOnly(params, ['_meta'])) return invalid();
        return ok({ supportedVersions, ...identity, ...noCache });
      case 'initialize': {
        if (modern) return missing();
        if (stage !== 'new' || !hasOnly(params, ['_meta', 'protocolVersion', 'capabilities', 'clientInfo']) ||
            typeof params.protocolVersion !== 'string' || !isObject(params.capabilities) ||
            !validClient(params.clientInfo)) return invalid();
        stage = 'waiting';
        const protocolVersion = legacyVersions.includes(params.protocolVersion) ?
          params.protocolVersion : legacyVersions[0];
        return ok({ protocolVersion, serverInfo, ...identity });
      }
      case 'ping':
        return hasOnly(params, ['_meta']) ? ok({}) : invalid();
      case 'tools/list':
        if (!hasOnly(params, ['_meta'])) return invalid();
        return ok({ tools: access.list(), ...(modern ? noCache : {}) });
      case 'tools/call': {
        if (!hasOnly(params, ['_meta', 'name', 'arguments']) || typeof params.name !== 'string' ||
            (params.arguments !== undefined && !isObject(params.arguments))) return invalid();
        const value = access.call(params.name, params.arguments ?? {});
        return value ? ok(value) : rpcError(id, -32602, '工具不可用。请检查工具名、会话权限和有效期。');
      }
      default:
        return missing();
    }
  };
}

const badFrame = () => rpcError(null, -32700, 'Parse error');
function handle(bytes, dispatch) {
  let message;
  try { message = parseDocument(bytes); } catch { return badFrame(); }
  try { return dispatch(message); } catch { return rpcError(message.id ?? null, -32603, 'Internal error'); }
}

async function serve(access) {
  const dispatch = connection(access);
  // Frame bytes before decoding UTF-8. Oversize records are discarded up to LF,
  // so their tail can never be interpreted as a second command.
  const buffer = Buffer.alloc(maxFrame);
  let size = 0;
  for await (const chunk of process.stdin) {
    let offset = 0;
    while (offset < chunk.length) {
      const end = chunk.indexOf(10, offset);
      const next = end < 0 ? chunk.length : end;
      const count = next - offset;
      if (size + count <= maxFrame) chunk.copy(buffer, size, offset, next);
      size = Math.min(size + count, maxFrame + 1);
      offset = next + 1;
      if (end < 0) break;
      const reply = size > maxFrame ? badFrame() : handle(buffer.subarray(0, size), dispatch);
      size = 0;
      if (reply && !process.stdout.write(JSON.stringify(reply) + '\n')) await once(process.stdout, 'drain');
    }
  }
  // A truncated final write never authorizes a tool invocation.
  if (size) process.stdout.write(JSON.stringify(badFrame()) + '\n');
}

process.stdout.on('error', () => process.exit(1));
let access;
try {
  access = openAccess(process.argv.slice(2));
} catch {
  process.stderr.write('无法启动。请检查本地 .json 授权文件是否有效，或使用 --demo。仅可写授权支持 --out。\n');
  process.exitCode = 2;
}
if (access) {
  try { await serve(access); } catch {
    process.stderr.write('MCP 本地连接已中断。\n');
    process.exitCode = 1;
  }
}
