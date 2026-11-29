import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { resolve } from 'node:path';

const root = resolve(import.meta.dirname, '..');
const protocolPaths = [
  'desktop/standalone-launcher/pad_launcher/src/main/ets/services/CrossDeviceProtocol.ts',
  'desktop/phone-companion/phone_companion/src/main/ets/services/CrossDeviceProtocol.ts'
];
const utilStub = `
const util = {
  TextEncoder: class {
    encode(text) { return new TextEncoder().encode(text); }
  },
  TextDecoder: {
    create() {
      return { decode(bytes) { return new TextDecoder('utf-8').decode(bytes); } };
    }
  }
};
export default util;
`;

async function loadProtocol(relativePath) {
  const original = readFileSync(resolve(root, relativePath), 'utf8');
  const source = original.replace("import util from '@ohos.util';", utilStub);
  const stripped = stripTypeScriptTypes(source, { mode: 'transform' });
  return import(`data:text/javascript;base64,${Buffer.from(stripped).toString('base64')}`);
}

function concatenate(chunks) {
  const size = chunks.reduce((total, chunk) => total + chunk.byteLength, 0);
  const output = new Uint8Array(size);
  let offset = 0;
  for (const chunk of chunks) {
    output.set(new Uint8Array(chunk), offset);
    offset += chunk.byteLength;
  }
  return output.buffer;
}

for (const path of protocolPaths) {
  const protocol = await loadProtocol(path);
  const decoder = new protocol.CrossDeviceFrameDecoder();
  const first = protocol.encodeCrossDeviceJson({ type: 'pair', deviceName: ' Revolution 手机 ' });
  const firstBytes = new Uint8Array(first);
  const frames = [];
  for (let index = 0; index < firstBytes.length; index++) {
    frames.push(...decoder.push(firstBytes.slice(index, index + 1).buffer));
  }
  assert.equal(frames.length, 1);
  assert.equal(frames[0].kind, 'json');
  assert.equal(frames[0].message.type, 'pair');
  assert.equal(frames[0].message.deviceName, ' Revolution 手机 ');

  const second = protocol.encodeCrossDeviceJson({ type: 'apps_request', requestId: 'r2' });
  const binaryPayload = new Uint8Array([0, 255, 1, 128, 42]);
  const binary = protocol.encodeCrossDeviceBinary(binaryPayload.buffer);
  const batchDecoder = new protocol.CrossDeviceFrameDecoder();
  const batch = batchDecoder.push(concatenate([second, binary]));
  assert.equal(batch.length, 2);
  assert.deepEqual(Array.from(batch[1].data), Array.from(binaryPayload));

  const invalidKind = new Uint8Array([9, 0, 0, 0, 0]);
  assert.throws(() => new protocol.CrossDeviceFrameDecoder().push(invalidKind.buffer));
  const oversized = new Uint8Array(5);
  new DataView(oversized.buffer).setUint32(1, protocol.CROSS_DEVICE_MAX_FRAME_BYTES + 1, false);
  assert.throws(() => new protocol.CrossDeviceFrameDecoder().push(oversized.buffer));

  for (const value of ['null', '[]', '"pair"', '{}', '{"type":1}']) {
    const payload = new TextEncoder().encode(value);
    const frame = new Uint8Array(5 + payload.length);
    frame[0] = 1;
    new DataView(frame.buffer).setUint32(1, payload.length, false);
    frame.set(payload, 5);
    assert.throws(() => new protocol.CrossDeviceFrameDecoder().push(frame.buffer));
  }

  for (const name of ['../escape.bin', '..\\escape.bin', '.', '..', '中文 文件.bin']) {
    const cleaned = protocol.safeCrossDeviceFileName(name);
    assert.ok(!cleaned.includes('/'));
    assert.ok(!cleaned.includes(String.fromCharCode(92)));
    assert.notEqual(cleaned, '.');
    assert.notEqual(cleaned, '..');
    assert.ok(cleaned.length > 0);
  }
}

assert.equal(
  readFileSync(resolve(root, protocolPaths[0]), 'utf8'),
  readFileSync(resolve(root, protocolPaths[1]), 'utf8'),
  'desktop and phone protocol implementations must stay identical'
);
console.log('Wireless protocol behavior checks passed');
