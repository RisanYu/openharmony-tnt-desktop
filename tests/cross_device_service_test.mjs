import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import vm from 'node:vm';

const root = new URL('../', import.meta.url);
const protocolPath = new URL('desktop/standalone-launcher/pad_launcher/src/main/ets/services/CrossDeviceProtocol.ts', root);
const desktopPath = new URL('desktop/standalone-launcher/pad_launcher/src/main/ets/services/CrossDeviceService.ts', root);
const phonePath = new URL('desktop/phone-companion/phone_companion/src/main/ets/services/PhoneLinkService.ts', root);

function loadSource(path) {
  return stripTypeScriptTypes(readFileSync(path, 'utf8'), { mode: 'transform' })
    .replace(/^import[\s\S]*?from\s+['"][^'"]+['"];\s*/gm, '')
    .replace(/\bexport\s+(?=(?:const|class|function)\b)/g, '');
}

async function settle() {
  for (let index = 0; index < 40; index++) {
    await Promise.resolve();
  }
  await new Promise((resolve) => setImmediate(resolve));
  await new Promise((resolve) => setImmediate(resolve));
}

function decodeFrames(protocol, buffers) {
  const size = buffers.reduce((total, buffer) => total + buffer.byteLength, 0);
  const bytes = new Uint8Array(size);
  let offset = 0;
  for (const buffer of buffers) {
    bytes.set(new Uint8Array(buffer), offset);
    offset += buffer.byteLength;
  }
  return new protocol.CrossDeviceFrameDecoder().push(bytes.buffer);
}

function createHarness(options = {}) {
  const files = new Map();
  const directories = new Set(['/desktop-cache', '/phone-cache', '/documents', '/exports']);
  const preferenceValues = new Map();
  const launched = [];
  const clients = [];
  const udpSockets = [];
  const udpPorts = new Map();
  const timers = new Map();
  const realNow = Date.now.bind(Date);
  let nowOffset = 0;
  let nextFd = 1;
  let nextTimer = 1;
  let serverEndpoint;
  let desktopDiscovery;
  let nextUdpPort = 45000;
  let lastPair;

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
    OpenMode: { READ_ONLY: 1, READ_WRITE: 2, CREATE: 4, TRUNC: 8, NOFOLLOW: 16 },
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
      const bytes = new Uint8Array(entry.bytes.byteLength + source.byteLength);
      bytes.set(entry.bytes, 0);
      bytes.set(source, entry.bytes.byteLength);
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

  class Endpoint {
    constructor(sourceAddress = '192.168.1.10') {
      this.handlers = new Map();
      this.sent = [];
      this.events = [];
      this.closed = false;
      this.remote = undefined;
      this.sourceAddress = sourceAddress;
    }
    async getRemoteAddress() {
      return { address: this.sourceAddress };
    }
    on(name, handler) {
      this.handlers.set(name, handler);
    }
    emit(name, value) {
      this.events.push(name);
      this.handlers.get(name)?.(value);
    }
    async send({ data }) {
      if (this.closed) {
        throw new Error('closed socket');
      }
      this.events.push('send');
      this.sent.push(new Uint8Array(data).slice().buffer);
      const remote = this.remote;
      queueMicrotask(() => {
        if (!this.closed && remote !== undefined && !remote.closed) {
          remote.emit('message', { message: data });
        }
      });
    }
    async close() {
      if (this.closed) {
        return;
      }
      this.events.push('close');
      this.closed = true;
      if (this.remote !== undefined) {
        this.remote.closed = true;
      }
      queueMicrotask(() => {
        this.emit('close');
        this.remote?.emit('close');
      });
    }
  }

  class Server extends Endpoint {
    async listen() {
      serverEndpoint = this;
      for (const client of clients.splice(0)) {
        connectPair(client);
      }
    }
  }

  class Client extends Endpoint {
    constructor(sourceAddress) {
      super(sourceAddress);
    }
    async connect() {
      if (serverEndpoint !== undefined) {
        connectPair(this);
      } else {
        clients.push(this);
      }
    }
  }

  class UdpSocket {
    constructor() {
      this.handlers = new Map();
      this.sent = [];
      this.closed = false;
      this.port = 0;
      this.extraOptions = undefined;
      udpSockets.push(this);
    }
    on(name, handler) {
      this.handlers.set(name, handler);
    }
    emit(name, value) {
      this.handlers.get(name)?.(value);
    }
    async bind({ port }) {
      assert.equal(this.closed, false);
      this.port = port || nextUdpPort++;
      udpPorts.set(this.port, this);
      if (port === 18082) {
        desktopDiscovery = this;
      }
    }
    async setExtraOptions(options) {
      this.extraOptions = options;
    }
    async send({ data, address }) {
      if (this.closed) {
        throw new Error('closed UDP socket');
      }
      this.sent.push({ data: new Uint8Array(data).slice().buffer, address: { ...address } });
      if (address.address === '255.255.255.255') {
        queueMicrotask(() => {
          if (!this.closed && desktopDiscovery !== undefined && !desktopDiscovery.closed) {
            desktopDiscovery.emit('message', {
              message: data,
              remoteInfo: { address: '192.168.1.20', port: this.port }
            });
          }
        });
        return;
      }
      const target = udpPorts.get(address.port);
      queueMicrotask(() => {
        if (!this.closed && target !== undefined && !target.closed) {
          target.emit('message', {
            message: data,
            remoteInfo: { address: '192.168.1.10', port: this.port }
          });
        }
      });
    }
    async close() {
      if (this.closed) {
        return;
      }
      this.closed = true;
      udpPorts.delete(this.port);
      if (desktopDiscovery === this) {
        desktopDiscovery = undefined;
      }
    }
  }

  function connectPair(client) {
    const server = new Endpoint(client.sourceAddress);
    client.remote = server;
    server.remote = client;
    lastPair = { client, server };
    serverEndpoint.emit('connect', server);
  }

  const util = {
    generateRandomUUID() {
      return String(nextTimer++).padEnd(32, 'A');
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

  const RealDate = Date;
  class TestDate extends RealDate {
    static now() {
      return realNow() + nowOffset;
    }
  }

  const context = vm.createContext({
    ArrayBuffer,
    DataView,
    Date: TestDate,
    JSON,
    Map,
    Number,
    Promise,
    queueMicrotask,
    TextEncoder,
    TextDecoder,
    Uint8Array,
    clearTimeout(id) { timers.delete(id); },
    setTimeout(callback, delay) {
      const id = nextTimer++;
      timers.set(id, { callback, delay });
      return id;
    },
    common: {},
    fs,
    socket: {
      constructTCPSocketServerInstance() { return new Server(); },
      constructTCPSocketInstance() { return new Client(); },
      constructUDPSocketInstance() { return new UdpSocket(); }
    },
    preferences: { async getPreferences() { return store; } },
    launcherBundleManager: {
      async getAllLauncherAbilityInfo() {
        return options.readSystemApps === undefined ? [] : options.readSystemApps();
      }
    },
    util
  });

  vm.runInContext(`${loadSource(protocolPath)}\nglobalThis.protocolDecoder = CrossDeviceFrameDecoder;\nglobalThis.encodeJson = encodeCrossDeviceJson;\nglobalThis.encodeBinary = encodeCrossDeviceBinary;\nglobalThis.maxFrameBytes = CROSS_DEVICE_MAX_FRAME_BYTES;`, context, {
    filename: 'CrossDeviceProtocol.ts'
  });
  vm.runInContext(`(function() { ${loadSource(desktopPath)}\nglobalThis.desktopService = CrossDeviceService; })()`, context, {
    filename: 'CrossDeviceService.ts'
  });
  vm.runInContext(`(function() { ${loadSource(phonePath)}\nglobalThis.phoneService = PhoneLinkService; })()`, context, {
    filename: 'PhoneLinkService.ts'
  });

  const desktopService = context.desktopService;
  const phoneService = context.phoneService;
  const protocol = {
    CrossDeviceFrameDecoder: context.protocolDecoder,
    encodeJson: context.encodeJson,
    encodeBinary: context.encodeBinary,
    CROSS_DEVICE_MAX_FRAME_BYTES: context.maxFrameBytes
  };
  const desktopContext = {
    cacheDir: '/desktop-cache',
    async startAbility(want) { launched.push(want); }
  };
  const phoneContext = {
    cacheDir: '/phone-cache',
    async startAbility(want) {
      if (options.startAbility !== undefined) {
        await options.startAbility(want);
      } else {
        launched.push(want);
      }
    }
  };

  return {
    desktopService,
    phoneService,
    protocol,
    files,
    preferenceValues,
    launched,
    desktopContext,
    phoneContext,
    async initialize() {
      desktopService.initialize(desktopContext);
      await settle();
      assert.equal(desktopService.getSnapshot().listening, true);
      phoneService.initialize(phoneContext);
    },
    async pair(token) {
      await this.initialize();
      const code = desktopService.getSnapshot().pairingCode;
      await phoneService.connect('192.168.1.10', token || code, ' Revolution 手机 ');
      await settle();
      return code;
    },
    async rawConnect(sourceAddress = '192.168.1.10') {
      const client = context.socket.constructTCPSocketInstance();
      client.sourceAddress = sourceAddress;
      await client.connect();
      await settle();
      return client;
    },
    advanceTime(milliseconds) {
      nowOffset += milliseconds;
    },
    fireTimers(delay) {
      for (const [id, timer] of [...timers]) {
        if (timer.delay === delay) {
          timers.delete(id);
          timer.callback();
        }
      }
    },
    frames(endpoint) {
      return decodeFrames(protocol, endpoint.sent);
    },
    lastPair() {
      return lastPair;
    }
  };
}

async function testLanDiscoveryRequiresExplicitPairing() {
  const harness = createHarness();
  await harness.initialize();
  assert.equal(harness.desktopService.getSnapshot().discoveryEnabled, false);
  await harness.desktopService.setDiscoveryEnabled(true);
  assert.equal(harness.desktopService.getSnapshot().discoveryEnabled, true);

  const scanning = harness.phoneService.discoverDesktops();
  await settle();
  assert.equal(harness.phoneService.getSnapshot().discoveryScanning, true);
  assert.equal(harness.phoneService.getSnapshot().discoveredDevices.length, 1);
  assert.equal(harness.phoneService.getSnapshot().discoveredDevices[0].address, '192.168.1.10');
  assert.equal(harness.desktopService.getSnapshot().discoveredDevices.length, 1);
  assert.equal(harness.desktopService.getSnapshot().discoveredDevices[0].name, 'Revolution 手机');
  assert.equal(harness.desktopService.getSnapshot().paired, false);
  assert.equal(harness.phoneService.getSnapshot().paired, false);

  harness.fireTimers(800);
  await settle();
  harness.fireTimers(800);
  await settle();
  harness.fireTimers(1600);
  await settle();
  await scanning;
  assert.equal(harness.phoneService.getSnapshot().discoveryScanning, false);
  assert.equal(harness.phoneService.getSnapshot().discoveredDevices.length, 1);

  await harness.desktopService.setDiscoveryEnabled(false);
  assert.equal(harness.desktopService.getSnapshot().discoveryEnabled, false);
  assert.equal(harness.desktopService.getSnapshot().discoveredDevices.length, 0);
}

async function testPairingRotationAndCommands() {
  const harness = createHarness();
  const originalCode = await harness.pair();
  assert.equal(harness.desktopService.getSnapshot().paired, true, JSON.stringify({
    desktop: harness.desktopService.getSnapshot(),
    phone: harness.phoneService.getSnapshot(),
    pair: harness.lastPair() === undefined ? undefined : {
      clientEvents: harness.lastPair().client.events,
      serverEvents: harness.lastPair().server.events,
      clientFrames: harness.frames(harness.lastPair().client),
      serverFrames: harness.frames(harness.lastPair().server)
    }
  }));
  assert.equal(harness.phoneService.getSnapshot().paired, true);
  const rotatedCode = harness.desktopService.getSnapshot().pairingCode;
  assert.notEqual(rotatedCode, originalCode);
  assert.equal(harness.preferenceValues.get('pairing_code'), rotatedCode);
  assert.equal(harness.phoneService.getSnapshot().settings.token, rotatedCode);

  harness.phoneService.setManualApps([{
    bundleName: 'com.example.notes',
    abilityName: 'NotesAbility',
    moduleName: 'entry',
    name: '笔记'
  }]);
  harness.desktopService.requestApps();
  await settle();
  assert.equal(harness.desktopService.getSnapshot().apps.length, 1);
  assert.equal(harness.desktopService.getSnapshot().apps[0].name, '笔记');
  harness.desktopService.launchApp(harness.desktopService.getSnapshot().apps[0]);
  await settle();
  assert.equal(harness.launched.length, 1);
  assert.equal(harness.launched[0].bundleName, 'com.example.notes');
  harness.phoneService.disconnect();
  await settle();
}

async function testBidirectionalTransfersAndExport() {
  const harness = createHarness();
  await harness.pair();
  harness.files.set('/documents/desktop.txt', { bytes: new TextEncoder().encode('desktop to phone'), offset: 0, closed: false });
  await harness.desktopService.sendFile('/documents/desktop.txt', 'desktop.txt');
  const phoneSnapshot = harness.phoneService.getSnapshot();
  assert.equal(phoneSnapshot.receivedName, 'desktop.txt');
  assert.equal(new TextDecoder().decode(harness.files.get(phoneSnapshot.receivedPath).bytes), 'desktop to phone');

  harness.files.set('/documents/phone.txt', { bytes: new TextEncoder().encode('phone to desktop'), offset: 0, closed: false });
  await harness.phoneService.sendFile('/documents/phone.txt', 'phone.txt');
  const desktopSnapshot = harness.desktopService.getSnapshot();
  assert.equal(desktopSnapshot.receivedName, 'phone.txt');
  assert.equal(new TextDecoder().decode(harness.files.get(desktopSnapshot.receivedPath).bytes), 'phone to desktop');

  await harness.desktopService.exportReceivedFile(
    '/exports/desktop-copy.txt',
    desktopSnapshot.receivedPath,
    desktopSnapshot.receivedName,
    desktopSnapshot.receivedId
  );
  await harness.phoneService.exportReceivedFile(
    '/exports/phone-copy.txt',
    phoneSnapshot.receivedPath,
    phoneSnapshot.receivedName,
    phoneSnapshot.receivedId
  );
  assert.equal(new TextDecoder().decode(harness.files.get('/exports/desktop-copy.txt').bytes), 'phone to desktop');
  assert.equal(new TextDecoder().decode(harness.files.get('/exports/phone-copy.txt').bytes), 'desktop to phone');
  harness.phoneService.disconnect();
  await settle();
}

async function testIncomingValidationBeforeWrites() {
  const harness = createHarness();
  await harness.pair();
  const phoneSide = harness.phoneService.service.client;
  assert.ok(phoneSide, 'phone should be paired before incoming-file checks');
  const desktopSide = phoneSide.remote;

  await phoneSide.send({ data: harness.protocol.encodeJson({
    type: 'file_begin', requestId: 'oversized-chunk', fileName: '../escape.bin', fileSize: 2
  }) });
  await settle();
  await phoneSide.send({ data: harness.protocol.encodeBinary(new Uint8Array([1, 2, 3]).buffer) });
  await settle();
  assert.equal(harness.files.has('/desktop-cache/revolution-inbox/escape.bin'), false);
  assert.equal([...harness.files.keys()].some((path) => path.includes('/revolution-inbox/') && path.endsWith('.part')), false);
  const failure = harness.frames(desktopSide).filter((frame) => frame.message?.stage === 'file_end').at(-1);
  assert.equal(failure.message.ok, false);
  assert.equal(failure.message.message, '文件分块超过声明大小');

  await phoneSide.send({ data: harness.protocol.encodeJson({
    type: 'file_begin', requestId: 'short-file', fileName: 'short.bin', fileSize: 3
  }) });
  await settle();
  await phoneSide.send({ data: harness.protocol.encodeBinary(new Uint8Array([1, 2]).buffer) });
  await phoneSide.send({ data: harness.protocol.encodeJson({ type: 'file_end', requestId: 'short-file' }) });
  await settle();
  assert.equal(harness.files.has('/desktop-cache/revolution-inbox/short.bin'), false);
  assert.equal([...harness.files.keys()].some((path) => path.includes('/revolution-inbox/') && path.endsWith('.part')), false);
  const shortFailure = harness.frames(desktopSide).filter((frame) => frame.message?.stage === 'file_end').at(-1);
  assert.equal(shortFailure.message.message, '文件大小校验失败');

  await phoneSide.send({ data: harness.protocol.encodeJson({
    type: 'file_begin', requestId: 'too-large', fileName: 'large.bin', fileSize: harness.protocol.CROSS_DEVICE_MAX_FRAME_BYTES + 1
  }) });
  await settle();
  assert.equal(harness.files.has('/desktop-cache/revolution-inbox/large.bin'), false);
  harness.phoneService.disconnect();
  await settle();
}

async function testDesktopSenderWaitsForAcceptanceAndTimeout() {
  const rejected = createHarness();
  await rejected.pair();
  rejected.files.set('/documents/rejected.txt', { bytes: new TextEncoder().encode('must not send'), offset: 0, closed: false });
  rejected.phoneService.service.beginIncomingFile = (message) => {
    rejected.phoneService.service.sendQuietly({
      type: 'result', requestId: message.requestId, stage: 'file_begin', ok: false, message: '手机存储不可用'
    });
  };
  const rejectedPhoneSide = rejected.phoneService.service.client;
  await assert.rejects(rejected.desktopService.sendFile('/documents/rejected.txt', 'rejected.txt'), /手机存储不可用/);
  assert.equal(rejected.frames(rejectedPhoneSide).some((frame) => frame.kind === 'binary'), false);

  const timedOut = createHarness();
  await timedOut.pair();
  timedOut.files.set('/documents/timeout.txt', { bytes: new TextEncoder().encode('waiting'), offset: 0, closed: false });
  timedOut.phoneService.service.beginIncomingFile = () => undefined;
  const pending = timedOut.desktopService.sendFile('/documents/timeout.txt', 'timeout.txt');
  const rejection = assert.rejects(pending, /手机未确认文件传输/);
  await settle();
  timedOut.fireTimers(15000);
  await rejection;
  await settle();
  assert.equal(timedOut.desktopService.getSnapshot().paired, false);
  assert.equal(timedOut.phoneService.getSnapshot().paired, false);
}

async function testReceiveTimeoutAndMalformedFrames() {
  const harness = createHarness();
  await harness.pair();
  const phoneSide = harness.phoneService.service.client;
  const desktopSide = phoneSide.remote;
  await phoneSide.send({ data: harness.protocol.encodeJson({
    type: 'file_begin', requestId: 'timeout', fileName: 'timeout.bin', fileSize: 4
  }) });
  await settle();
  harness.fireTimers(30000);
  await settle();
  assert.equal(harness.files.has('/desktop-cache/revolution-inbox/timeout.bin'), false);
  assert.equal([...harness.files.keys()].some((path) => path.includes('/revolution-inbox/') && path.endsWith('.part')), false);
  const timeoutFailure = harness.frames(desktopSide).filter((frame) => frame.message?.stage === 'file_end').at(-1);
  assert.equal(timeoutFailure.message.message, '文件接收超时');
  harness.phoneService.disconnect();
  await settle();

  const malformed = createHarness();
  await malformed.initialize();
  const unpaired = await malformed.rawConnect();
  await unpaired.send({ data: malformed.protocol.encodeBinary(new Uint8Array([1, 2, 3]).buffer) });
  await settle();
  assert.equal(unpaired.closed, true);
  assert.equal(malformed.frames(unpaired.remote).at(-1).message.message, '设备尚未配对');

  const raw = await malformed.rawConnect();
  await raw.send({ data: new Uint8Array([9, 0, 0, 0, 0]).buffer });
  await settle();
  assert.equal(raw.closed, true);
  assert.equal(malformed.desktopService.getSnapshot().paired, false);
  assert.equal(malformed.frames(raw.remote).at(-1).message.message, '无线数据格式无效');
}

async function testPairingDeadlineAndCloseCleanup() {
  const harness = createHarness();
  await harness.initialize();
  const idle = await harness.rawConnect();
  assert.equal(idle.remote.events.includes('end'), false);
  harness.fireTimers(15000);
  await settle();
  assert.equal(idle.closed, true);
  assert.equal(harness.desktopService.getSnapshot().listening, true);
  assert.equal(harness.desktopService.getSnapshot().paired, false);

  await harness.pair();
  const client = harness.phoneService.service.client;
  assert.equal(client.remote.events.includes('end'), false);
  await client.close();
  await settle();
  assert.equal(harness.desktopService.getSnapshot().paired, false);
  assert.equal(harness.desktopService.getSnapshot().listening, true);
}

async function testPairingRateLimit() {
  const harness = createHarness();
  await harness.initialize();
  const code = harness.desktopService.getSnapshot().pairingCode;
  for (let index = 0; index < 5; index++) {
    const client = await harness.rawConnect('192.168.1.50');
    await client.send({ data: harness.protocol.encodeJson({ type: 'pair', token: 'WRONG12', deviceName: '攻击来源' }) });
    await settle();
    assert.equal(client.closed, true);
    assert.equal(harness.frames(client.remote).at(-1).message.message, '配对码不正确');
  }
  const blocked = await harness.rawConnect('192.168.1.50');
  await blocked.send({ data: harness.protocol.encodeJson({ type: 'pair', token: 'WRONG12', deviceName: '攻击来源' }) });
  await settle();
  assert.equal(harness.frames(blocked.remote).at(-1).message.message, '配对尝试过于频繁，请稍后重试');

  const other = await harness.rawConnect('192.168.1.51');
  await other.send({ data: harness.protocol.encodeJson({ type: 'pair', token: code, deviceName: '合法手机' }) });
  await settle();
  assert.equal(harness.desktopService.getSnapshot().paired, true);
  const rotatedCode = harness.desktopService.getSnapshot().pairingCode;
  await other.close();
  await settle();

  harness.advanceTime(30001);
  const retry = await harness.rawConnect('192.168.1.50');
  await retry.send({ data: harness.protocol.encodeJson({ type: 'pair', token: rotatedCode, deviceName: '重试手机' }) });
  await settle();
  assert.equal(harness.desktopService.getSnapshot().paired, true);
}

async function testStaleAsyncResponsesStayOnOriginalConnection() {
  let resolveApps;
  let resolveLaunch;
  const appsReady = new Promise((resolve) => { resolveApps = resolve; });
  const launchReady = new Promise((resolve) => { resolveLaunch = resolve; });
  const launchStarts = [];
  const harness = createHarness({
    readSystemApps: () => appsReady,
    startAbility: (want) => {
      launchStarts.push(want);
      return launchReady;
    }
  });
  await harness.pair();
  const oldClient = harness.phoneService.service.client;
  const app = {
    bundleName: 'com.example.notes',
    abilityName: 'NotesAbility',
    moduleName: 'entry',
    name: '笔记'
  };
  harness.desktopService.requestApps();
  harness.desktopService.launchApp(app);
  await settle();
  const oldRequests = harness.frames(oldClient.remote).filter((frame) => frame.message?.type === 'apps_request' || frame.message?.type === 'launch');
  assert.equal(oldRequests.length, 2);
  const oldRequestIds = new Set(oldRequests.map((frame) => frame.message.requestId));
  assert.equal(launchStarts.length, 1);

  harness.phoneService.disconnect();
  await settle();
  await harness.phoneService.connect('192.168.1.10', harness.desktopService.getSnapshot().pairingCode, '新连接');
  await settle();
  const newClient = harness.phoneService.service.client;
  assert.notEqual(newClient, oldClient);
  assert.equal(harness.desktopService.getSnapshot().paired, true);

  resolveApps([{
    elementName: { bundleName: app.bundleName, abilityName: app.abilityName, moduleName: app.moduleName },
    applicationInfo: { label: app.name }
  }]);
  resolveLaunch();
  await settle();
  const newResponses = harness.frames(newClient);
  assert.equal(newResponses.some((frame) => frame.message?.type === 'apps' && oldRequestIds.has(frame.message.requestId)), false);
  assert.equal(newResponses.some((frame) => frame.message?.type === 'result' && oldRequestIds.has(frame.message.requestId)), false);
  assert.equal(harness.desktopService.getSnapshot().apps.length, 0);

  harness.desktopService.requestApps();
  await settle();
  assert.equal(harness.desktopService.getSnapshot().apps.length, 1);
  harness.desktopService.launchApp(app);
  await settle();
  const currentResponses = harness.frames(newClient);
  assert.equal(currentResponses.some((frame) => frame.message?.type === 'result' && frame.message.ok === true), true, JSON.stringify({
    currentResponses,
    phone: harness.phoneService.getSnapshot(),
    desktop: harness.desktopService.getSnapshot()
  }));
  assert.equal(launchStarts.length, 2);
}

async function testReceivedFilesAreAtomicAndIdentitySafe() {
  const harness = createHarness();
  await harness.pair();
  const phoneClient = harness.phoneService.service.client;

  async function verifyReceiver(label, sendFile, getSnapshot, exportFile, sender, beginType, endType, directory) {
    harness.files.set('/documents/identity.txt', { bytes: new TextEncoder().encode('first'), offset: 0, closed: false });
    await sendFile('/documents/identity.txt', 'identity.txt');
    const first = getSnapshot();
    assert.equal(first.receivedName, 'identity.txt');
    assert.ok(first.receivedId.length > 0);
    assert.equal(first.receivedPath.endsWith('.part'), false);
    assert.equal(new TextDecoder().decode(harness.files.get(first.receivedPath).bytes), 'first');

    await sender.send({ data: harness.protocol.encodeJson({
      type: beginType, requestId: `${label}-partial`, fileName: 'identity.txt', fileSize: 6
    }) });
    await settle();
    await sender.send({ data: harness.protocol.encodeBinary(new TextEncoder().encode('abc').buffer) });
    await settle();
    assert.equal(getSnapshot().receivedId, first.receivedId);
    assert.equal(new TextDecoder().decode(harness.files.get(first.receivedPath).bytes), 'first');
    assert.equal([...harness.files.keys()].filter((path) => path.startsWith(directory) && path.endsWith('.part')).length, 1);

    await sender.send({ data: harness.protocol.encodeJson({ type: endType, requestId: `${label}-partial` }) });
    await settle();
    assert.equal(getSnapshot().receivedId, first.receivedId);
    assert.equal(new TextDecoder().decode(harness.files.get(first.receivedPath).bytes), 'first');
    assert.equal([...harness.files.keys()].filter((path) => path.startsWith(directory) && path.endsWith('.part')).length, 0);

    const firstExport = `/exports/${label}-first.txt`;
    await exportFile(firstExport, first.receivedPath, first.receivedName, first.receivedId);
    assert.equal(new TextDecoder().decode(harness.files.get(firstExport).bytes), 'first');

    harness.files.set('/documents/identity.txt', { bytes: new TextEncoder().encode('second'), offset: 0, closed: false });
    await sendFile('/documents/identity.txt', 'identity.txt');
    const second = getSnapshot();
    assert.notEqual(second.receivedPath, first.receivedPath);
    assert.notEqual(second.receivedId, first.receivedId);
    assert.equal(new TextDecoder().decode(harness.files.get(first.receivedPath).bytes), 'first');
    assert.equal(new TextDecoder().decode(harness.files.get(second.receivedPath).bytes), 'second');
    assert.equal([...harness.files.keys()].filter((path) => path.startsWith(directory) && path.endsWith('.part')).length, 0);

    await assert.rejects(
      exportFile(`/exports/${label}-stale.txt`, first.receivedPath, first.receivedName, first.receivedId),
      /接收文件已变化/
    );
    assert.equal(harness.files.has(`/exports/${label}-stale.txt`), false);
    const secondExport = `/exports/${label}-second.txt`;
    await exportFile(secondExport, second.receivedPath, second.receivedName, second.receivedId);
    assert.equal(new TextDecoder().decode(harness.files.get(secondExport).bytes), 'second');
  }

  await verifyReceiver(
    'phone',
    (uri, name) => harness.desktopService.sendFile(uri, name),
    () => harness.phoneService.getSnapshot(),
    (uri, path, name, id) => harness.phoneService.exportReceivedFile(uri, path, name, id),
    phoneClient.remote,
    'file_send_begin',
    'file_send_end',
    '/phone-cache/revolution-tnt/'
  );
  await verifyReceiver(
    'desktop',
    (uri, name) => harness.phoneService.sendFile(uri, name),
    () => harness.desktopService.getSnapshot(),
    (uri, path, name, id) => harness.desktopService.exportReceivedFile(uri, path, name, id),
    phoneClient,
    'file_begin',
    'file_end',
    '/desktop-cache/revolution-inbox/'
  );
}

const tests = [
  testLanDiscoveryRequiresExplicitPairing,
  testPairingRotationAndCommands,
  testBidirectionalTransfersAndExport,
  testIncomingValidationBeforeWrites,
  testDesktopSenderWaitsForAcceptanceAndTimeout,
  testReceiveTimeoutAndMalformedFrames,
  testPairingDeadlineAndCloseCleanup,
  testPairingRateLimit,
  testStaleAsyncResponsesStayOnOriginalConnection,
  testReceivedFilesAreAtomicAndIdentitySafe
];

for (const test of tests) {
  await test();
}
console.log('Desktop and phone wireless integration checks passed');
