import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import vm from 'node:vm';

const root = new URL('../', import.meta.url);
const protocolPath = new URL('desktop/phone-companion/phone_companion/src/main/ets/services/CrossDeviceProtocol.ts', root);
const servicePath = new URL('desktop/phone-companion/phone_companion/src/main/ets/services/PhoneLinkService.ts', root);

function loadSource(path) {
  return stripTypeScriptTypes(readFileSync(path, 'utf8'), { mode: 'transform' })
    .replace(/^import[\s\S]*?from\s+['"][^'"]+['"];\s*/gm, '')
    .replace(/\bexport\s+(?=(?:const|class|function)\b)/g, '');
}

function jsonFrame(message) {
  const payload = new TextEncoder().encode(JSON.stringify(message));
  const frame = new Uint8Array(5 + payload.length);
  frame[0] = 1;
  new DataView(frame.buffer).setUint32(1, payload.length, false);
  frame.set(payload, 5);
  return frame.buffer;
}

function createHarness({ systemApps, launchError, rejectFileBegin = false } = {}) {
  const sockets = [];
  const launched = [];
  const files = new Map();
  const directories = new Set(['/cache']);
  const preferenceValues = new Map();
  let nextFd = 1;
  let nextUuid = 1;

  const store = {
    async get(key, fallback) {
      return preferenceValues.has(key) ? preferenceValues.get(key) : fallback;
    },
    async put(key, value) {
      preferenceValues.set(key, value);
    },
    async flush() {}
  };

  const fs = {
    OpenMode: {
      READ_ONLY: 1,
      READ_WRITE: 2,
      CREATE: 4,
      TRUNC: 8,
      NOFOLLOW: 16
    },
    accessSync(path) {
      return directories.has(path) || files.has(path);
    },
    mkdirSync(path) {
      directories.add(path);
    },
    openSync(path, mode) {
      if ((mode & fs.OpenMode.READ_ONLY) !== 0 && !files.has(path)) {
        throw new Error('missing source file');
      }
      if ((mode & fs.OpenMode.TRUNC) !== 0 || !files.has(path)) {
        files.set(path, { bytes: new Uint8Array(0), offset: 0, closed: false });
      }
      const entry = files.get(path);
      const fd = nextFd++;
      entry.fd = fd;
      entry.offset = 0;
      entry.closed = false;
      return { fd, path };
    },
    statSync(fd) {
      const entry = [...files.values()].find((value) => value.fd === fd);
      assert.ok(entry, `unknown fd ${fd}`);
      return { size: entry.bytes.byteLength };
    },
    readSync(fd, buffer, options) {
      const entry = [...files.values()].find((value) => value.fd === fd);
      assert.ok(entry, `unknown fd ${fd}`);
      const target = new Uint8Array(buffer);
      const offset = options?.offset ?? entry.offset;
      const length = Math.min(options?.length ?? target.byteLength, entry.bytes.byteLength - offset);
      if (length <= 0) {
        return 0;
      }
      target.set(entry.bytes.slice(offset, offset + length), 0);
      entry.offset = offset + length;
      return length;
    },
    writeSync(fd, buffer) {
      const entry = [...files.values()].find((value) => value.fd === fd);
      assert.ok(entry, `unknown fd ${fd}`);
      const source = new Uint8Array(buffer);
      const previous = entry.bytes;
      const bytes = new Uint8Array(previous.byteLength + source.byteLength);
      bytes.set(previous, 0);
      bytes.set(source, previous.byteLength);
      entry.bytes = bytes;
      entry.offset = bytes.byteLength;
      return source.byteLength;
    },
    closeSync(fd) {
      const entry = [...files.values()].find((value) => value.fd === fd);
      if (entry !== undefined) {
        entry.closed = true;
      }
    },
    unlinkSync(path) {
      files.delete(path);
    },
    renameSync(source, destination) {
      const entry = files.get(source);
      assert.ok(entry, `missing rename source ${source}`);
      assert.equal(files.has(destination), false, `rename destination already exists ${destination}`);
      files.delete(source);
      files.set(destination, entry);
    },
    async copyFile(source, destination) {
      const entry = files.get(source);
      assert.ok(entry, `missing copy source ${source}`);
      files.set(destination, { bytes: entry.bytes.slice(), offset: 0, closed: false });
    }
  };

  class FakeSocket {
    constructor() {
      this.handlers = new Map();
      this.sent = [];
      this.closed = false;
    }
    on(name, handler) {
      this.handlers.set(name, handler);
    }
    async connect() {}
    async send({ data }) {
      const bytes = new Uint8Array(data).slice();
      this.sent.push(bytes);
      if (bytes[0] === 1) {
        const message = JSON.parse(new TextDecoder().decode(bytes.slice(5)));
        if (message.type === 'file_begin' || message.type === 'file_end') {
          this.emit('message', {
            message: jsonFrame({
              type: 'result',
              requestId: message.requestId,
              stage: message.type === 'file_begin' ? 'file_begin' : 'file_end',
              ok: !(rejectFileBegin && message.type === 'file_begin'),
              message: rejectFileBegin && message.type === 'file_begin' ? '电脑磁盘已满' : '已确认'
            })
          });
        }
      }
    }
    async close() {
      if (!this.closed) {
        this.closed = true;
        this.handlers.get('close')?.();
      }
    }
    emit(name, value) {
      this.handlers.get(name)?.(value);
    }
  }

  const util = {
    generateRandomUUID() {
      return `transfer-${nextUuid++}`;
    },
    TextEncoder: class {
      encode(text) { return new TextEncoder().encode(text); }
    },
    TextDecoder: {
      create() {
        return { decode(bytes) { return new TextDecoder().decode(bytes); } };
      }
    }
  };

  const context = vm.createContext({
    ArrayBuffer,
    DataView,
    Date,
    Promise,
    TextEncoder,
    TextDecoder,
    Uint8Array,
    clearTimeout,
    setTimeout,
    console,
    common: {},
    fs,
    socket: {
      constructTCPSocketInstance() {
        const socket = new FakeSocket();
        sockets.push(socket);
        return socket;
      }
    },
    preferences: {
      async getPreferences() {
        return store;
      }
    },
    launcherBundleManager: {
      async getAllLauncherAbilityInfo() {
        if (systemApps instanceof Error) {
          throw systemApps;
        }
        return systemApps ?? [];
      }
    },
    util
  });

  vm.runInContext(loadSource(protocolPath), context, { filename: 'CrossDeviceProtocol.ts' });
  vm.runInContext(`${loadSource(servicePath)}\nglobalThis.service = PhoneLinkService;\nglobalThis.encodeJson = encodeCrossDeviceJson;\nglobalThis.encodeBinary = encodeCrossDeviceBinary;`, context, {
    filename: 'PhoneLinkService.ts'
  });

  const harness = {
    service: context.service,
    sockets,
    launched,
    files,
    preferenceValues,
    context: {
      cacheDir: '/cache',
      async startAbility(want) {
        if (launchError !== undefined) {
          throw launchError;
        }
        launched.push(want);
      }
    },
    encodeJson(message) {
      return new Uint8Array(context.encodeJson(message));
    },
    encodeBinary(data) {
      return new Uint8Array(context.encodeBinary(data.buffer.slice(data.byteOffset, data.byteOffset + data.byteLength)));
    }
  };

  harness.receive = async (socket, ...frames) => {
    const size = frames.reduce((total, frame) => total + frame.byteLength, 0);
    const combined = new Uint8Array(size);
    let offset = 0;
    for (const frame of frames) {
      combined.set(frame, offset);
      offset += frame.byteLength;
    }
    socket.emit('message', { message: combined.buffer });
    await settle();
  };
  harness.messages = (socket) => socket.sent.map((frame) => JSON.parse(new TextDecoder().decode(frame.slice(5))));
  harness.connect = async () => {
    harness.service.initialize(harness.context);
    await harness.service.connect('192.168.1.2', 'pairing-code', '测试手机');
    const socket = sockets.at(-1);
    await harness.receive(socket, harness.encodeJson({ type: 'paired', ok: true, desktopName: 'Revolution III' }));
    return socket;
  };
  return harness;
}

async function settle() {
  await new Promise((resolve) => setImmediate(resolve));
  await new Promise((resolve) => setImmediate(resolve));
}

async function testManualFallbackAndLaunch() {
  const harness = createHarness({ systemApps: new Error('permission denied') });
  harness.service.initialize(harness.context);
  harness.service.setManualApps([{
    bundleName: 'com.example.notes',
    abilityName: 'NotesAbility',
    moduleName: 'entry',
    name: '笔记'
  }]);
  const socket = await harness.connect();
  await harness.receive(socket, harness.encodeJson({ type: 'apps_request', requestId: 'apps-1' }));
  const apps = harness.messages(socket).find((message) => message.type === 'apps');
  assert.equal(apps.ok, true);
  assert.equal(apps.apps[0].name, '笔记');
  assert.match(apps.message, /手动应用清单/);

  await harness.receive(socket, harness.encodeJson({
    type: 'launch',
    requestId: 'launch-1',
    bundleName: 'com.example.notes',
    abilityName: 'NotesAbility',
    moduleName: 'entry'
  }));
  assert.equal(JSON.stringify(harness.launched[0]), JSON.stringify({
    bundleName: 'com.example.notes',
    abilityName: 'NotesAbility',
    moduleName: 'entry'
  }));
  const result = harness.messages(socket).find((message) => message.requestId === 'launch-1');
  assert.equal(result.ok, true);
  harness.service.shutdown();
}

async function testIncomingFileValidation() {
  const harness = createHarness();
  const socket = await harness.connect();
  await harness.receive(
    socket,
    harness.encodeJson({ type: 'file_send_begin', requestId: 'file-1', fileName: '../../report.txt', fileSize: 5 }),
    harness.encodeBinary(new TextEncoder().encode('hello')),
    harness.encodeJson({ type: 'file_send_end', requestId: 'file-1' })
  );
  const snapshot = harness.service.getSnapshot();
  assert.equal(snapshot.receivedName, 'report.txt');
  assert.ok(harness.files.has(snapshot.receivedPath), JSON.stringify(harness.messages(socket)));
  assert.equal(new TextDecoder().decode(harness.files.get(snapshot.receivedPath).bytes), 'hello');
  assert.equal(harness.messages(socket).at(-1).ok, true);

  await harness.receive(
    socket,
    harness.encodeJson({ type: 'file_send_begin', requestId: 'file-2', fileName: 'partial.txt', fileSize: 8 }),
    harness.encodeBinary(new TextEncoder().encode('short')),
    harness.encodeJson({ type: 'file_send_end', requestId: 'file-2' })
  );
  assert.equal(harness.files.has('/cache/revolution-tnt/partial.txt'), false);
  assert.equal([...harness.files.keys()].some((path) => path.includes('/revolution-tnt/') && path.endsWith('.part')), false);
  assert.equal(harness.messages(socket).at(-1).message, '文件大小校验失败');

  await harness.receive(socket, harness.encodeJson({
    type: 'file_send_begin',
    requestId: 'file-3',
    fileName: 'large.txt',
    fileSize: 64 * 1024 * 1024 + 1
  }));
  assert.equal(harness.files.has('/cache/revolution-tnt/large.txt'), false);
  assert.equal(harness.messages(socket).at(-1).message, '文件大小不受支持');

  await harness.receive(socket, harness.encodeJson({
    type: 'file_send_begin',
    requestId: 'file-4',
    fileName: 'interrupted.txt',
    fileSize: 4
  }));
  harness.service.disconnect();
  assert.equal(harness.files.has('/cache/revolution-tnt/interrupted.txt'), false);
  assert.equal([...harness.files.keys()].some((path) => path.includes('/revolution-tnt/') && path.endsWith('.part')), false);
  assert.equal(socket.closed, true);
}

async function testOutgoingFileRejection() {
  const harness = createHarness({ rejectFileBegin: true });
  harness.files.set('/selected/report.txt', { bytes: new TextEncoder().encode('report'), offset: 0, closed: false });
  const socket = await harness.connect();
  await assert.rejects(harness.service.sendFile('/selected/report.txt', 'report.txt'), /电脑磁盘已满/);
  assert.equal(harness.service.getSnapshot().connected, false);
  assert.equal(socket.sent.filter((frame) => frame[0] === 2).length, 0);
}

async function testOutgoingFileAndMalformedFrame() {
  const harness = createHarness();
  const source = new TextEncoder().encode('phone-to-desktop');
  harness.files.set('/selected/report.txt', { bytes: source, offset: 0, closed: false });
  const socket = await harness.connect();
  await harness.service.sendFile('/selected/report.txt', 'report.txt');
  assert.equal(socket.sent[1][0], 1);
  assert.equal(JSON.parse(new TextDecoder().decode(socket.sent[1].slice(5))).type, 'file_begin');
  assert.equal(socket.sent[2][0], 2);
  assert.equal(new TextDecoder().decode(socket.sent[2].slice(5)), 'phone-to-desktop');
  assert.equal(JSON.parse(new TextDecoder().decode(socket.sent[3].slice(5))).type, 'file_end');

  await harness.receive(socket, new Uint8Array([3, 0, 0, 0, 0]));
  assert.equal(harness.service.getSnapshot().connected, false);
  assert.match(harness.service.getSnapshot().status, /无效的无线数据/);
  assert.equal(socket.closed, true);
}

await testManualFallbackAndLaunch();
await testIncomingFileValidation();
await testOutgoingFileRejection();
await testOutgoingFileAndMalformedFrame();
console.log('Phone link service behavior checks passed');
