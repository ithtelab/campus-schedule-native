// JSON.parse alone silently keeps the last of two conflicting field values.
// Reject duplicate keys, including escaped spellings, in both grants and RPCs.
const utf8 = new TextDecoder('utf-8', { fatal: true });

export function parseDocument(bytes) {
  const text = utf8.decode(bytes);
  const value = JSON.parse(text);
  const scopes = [];
  for (const token of text.matchAll(/("(?:[^"\\]|\\.)*")(\s*:)?|[{}[\]]/g)) {
    const part = token[0];
    if (part[0] === '"') {
      if (token[2]) {
        const key = JSON.parse(token[1]);
        const object = scopes.at(-1);
        if (object.has(key)) throw new Error('Duplicate key');
        object.add(key);
      }
    } else if (part === '{' || part === '[') {
      if (scopes.length >= 32) throw new Error('Too deeply nested');
      scopes.push(part === '{' ? new Set() : null);
    } else {
      scopes.pop();
    }
  }
  return value;
}

export function isObject(value) {
  return value !== null && typeof value === 'object' && !Array.isArray(value);
}

export function hasOnly(value, keys) {
  return isObject(value) && Object.keys(value).every(key => keys.includes(key));
}
