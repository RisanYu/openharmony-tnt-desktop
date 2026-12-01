import common from '@ohos.app.ability.common';
import fs from '@ohos.file.fs';
import socket from '@ohos.net.socket';
import preferences from '@ohos.data.preferences';
import util from '@ohos.util';
import {
  CrossDeviceApp,
  CrossDeviceDiscoveredDevice,
  CrossDeviceDiscoveryMessage,
  CrossDeviceFrameDecoder,
  CrossDeviceMessage,
  CROSS_DEVICE_DISCOVERY_PORT,
  CROSS_DEVICE_DISCOVERY_PROTOCOL,
  CROSS_DEVICE_DISCOVERY_VERSION,
  CROSS_DEVICE_MAX_CHUNK_BYTES,
  CROSS_DEVICE_MAX_FRAME_BYTES,
  CROSS_DEVICE_PORT,
  ProtocolFrame,
  decodeCrossDeviceDiscovery,
  encodeCrossDeviceBinary,
  encodeCrossDeviceDiscovery,
  encodeCrossDeviceJson,
  isCrossDeviceIPv4,
  safeCrossDeviceDiscoveryName,
  safeCrossDeviceFileName
} from './CrossDeviceProtocol';

export interface CrossDeviceSnapshot {
  listening: boolean;
  pairingCode: string;
  paired: boolean;
  phoneName: string;
  apps: CrossDeviceApp[];
  status: string;
  lastTransfer: string;
  receivedPath: string;
  receivedName: string;
  receivedId: string;
  discoveryEnabled: boolean;
  discoveryStatus: string;
  discoveredDevices: CrossDeviceDiscoveredDevice[];
}

interface PendingAck {
  stage: string;
  resolve: (message: CrossDeviceMessage) => void;
  reject: (error: Error) => void;
  timer: number;
}

interface IncomingFile {
  requestId: string;
  id: string;
  name: string;
  path: string;
  finalPath: string;
  expectedSize: number;
  receivedSize: number;
  file: fs.File;
}

interface PairFailures {
  count: number;
  retryAfter: number;
  resetAt: number;
}

const PREFERENCES_NAME = 'duo_cross_device';
const FILE_ACK_TIMEOUT_MS = 15000;
const FILE_FINAL_ACK_TIMEOUT_MS = 120000;
const FILE_RECEIVE_TIMEOUT_MS = 30000;
const PAIRING_TIMEOUT_MS = 15000;
const MAX_PAIR_FAILURES = 5;
const PAIR_RETRY_DELAY_MS = 30000;
const DISCOVERY_RESPONSE_INTERVAL_MS = 1000;
const DISCOVERY_DEVICE_LIMIT = 16;
const DISCOVERY_SOURCE_LIMIT = 64;

export class CrossDeviceService {
  private static service: CrossDeviceService = new CrossDeviceService();
  private context?: common.Context;
  private store?: preferences.Preferences;
  private server?: socket.TCPSocketServer;
  private client?: socket.TCPSocketConnection;
  private decoder: CrossDeviceFrameDecoder = new CrossDeviceFrameDecoder();
  private paired: boolean = false;
  private pairingCode: string = '';
  private phoneName: string = '';
  private apps: CrossDeviceApp[] = [];
  private status: string = '未启动';
  private lastTransfer: string = '';
  private listening: boolean = false;
  private incomingFile?: IncomingFile;
  private incomingTimer?: number;
  private pendingAcks: Map<string, PendingAck> = new Map();
  private receivedPath: string = '';
  private receivedName: string = '';
  private receivedId: string = '';
  private pairingTimer?: number;
  private clientAddresses: Map<socket.TCPSocketConnection, string> = new Map();
  private pairFailures: Map<string, PairFailures> = new Map();
  private clientSequence: number = 0;
  private listeners: Array<(snapshot: CrossDeviceSnapshot) => void> = [];
  private requestSequence: number = 0;
  private outbound: Promise<void> = Promise.resolve();
  private transfer: Promise<void> = Promise.resolve();
  private discoverySocket?: socket.UDPSocket;
  private discoveryEnabled: boolean = false;
  private discoveryStatus: string = '未开启';
  private discoveredDevices: Map<string, CrossDeviceDiscoveredDevice> = new Map();
  private discoveryResponses: Map<string, number> = new Map();

  static initialize(context: common.Context): void {
    CrossDeviceService.service.context = context;
    CrossDeviceService.service.start();
  }

  static getSnapshot(): CrossDeviceSnapshot {
    const service = CrossDeviceService.service;
    return {
      listening: service.listening,
      pairingCode: service.pairingCode,
      paired: service.paired,
      phoneName: service.phoneName,
      apps: service.apps.slice(),
      status: service.status,
      lastTransfer: service.lastTransfer,
      receivedPath: service.receivedPath,
      receivedName: service.receivedName,
      receivedId: service.receivedId,
      discoveryEnabled: service.discoveryEnabled,
      discoveryStatus: service.discoveryStatus,
      discoveredDevices: service.discoveredDeviceList()
    };
  }

  static addListener(listener: (snapshot: CrossDeviceSnapshot) => void): void {
    CrossDeviceService.service.listeners.push(listener);
    listener(CrossDeviceService.getSnapshot());
  }

  static removeListener(listener: (snapshot: CrossDeviceSnapshot) => void): void {
    const service = CrossDeviceService.service;
    const index = service.listeners.indexOf(listener);
    if (index >= 0) {
      service.listeners.splice(index, 1);
    }
  }

  static requestApps(): void {
    CrossDeviceService.service.sendQuietly({
      type: 'apps_request',
      requestId: CrossDeviceService.service.nextRequestId()
    });
  }

  static launchApp(app: CrossDeviceApp): void {
    CrossDeviceService.service.sendQuietly({
      type: 'launch',
      requestId: CrossDeviceService.service.nextRequestId(),
      bundleName: app.bundleName,
      abilityName: app.abilityName,
      moduleName: app.moduleName
    });
  }

  static sendFile(uri: string, fileName: string): Promise<void> {
    const service = CrossDeviceService.service;
    const pending = service.transfer.then(async (): Promise<void> => {
      await service.sendSelectedFile(uri, fileName);
    });
    service.transfer = pending.catch(() => undefined);
    return pending;
  }

  static async exportReceivedFile(
    uri: string,
    sourcePath: string,
    expectedName: string,
    receivedId: string
  ): Promise<void> {
    const service = CrossDeviceService.service;
    if (sourcePath.length === 0 || uri.length === 0 || receivedId.length === 0) {
      throw new Error('没有可导出的接收文件');
    }
    if (sourcePath !== service.receivedPath || expectedName !== service.receivedName || receivedId !== service.receivedId) {
      throw new Error('接收文件已变化，请重新导出');
    }
    await fs.copyFile(sourcePath, uri);
    service.status = `已导出 ${expectedName}`;
    service.notify();
  }

  static async setDiscoveryEnabled(enabled: boolean): Promise<void> {
    const service = CrossDeviceService.service;
    if (!enabled) {
      service.disableDiscovery();
      return;
    }
    if (service.discoverySocket !== undefined) {
      return;
    }
    const discovery = socket.constructUDPSocketInstance();
    service.discoverySocket = discovery;
    service.discoveryEnabled = true;
    service.discoveryStatus = '正在开启局域网发现…';
    service.notify();
    discovery.on('message', (value: socket.SocketMessageInfo) => service.handleDiscoveryMessage(discovery, value));
    discovery.on('error', () => {
      if (service.discoverySocket !== discovery) {
        return;
      }
      service.discoverySocket = undefined;
      service.discoveryEnabled = false;
      service.discoveryStatus = '局域网发现失败，可继续手动输入 IP';
      service.notify();
    });
    try {
      await discovery.bind({ address: '0.0.0.0', port: CROSS_DEVICE_DISCOVERY_PORT });
    } catch (error) {
      if (service.discoverySocket === discovery) {
        service.discoverySocket = undefined;
        service.discoveryEnabled = false;
        service.discoveryStatus = '发现端口被占用，可继续手动输入 IP';
        service.notify();
      }
      try {
        await discovery.close();
      } catch (closeError) {
      }
      throw new Error('无法开启局域网发现，请检查端口占用');
    }
    if (service.discoverySocket === discovery) {
      service.discoveryStatus = '局域网发现已开启 · 等待手机伴端';
      service.notify();
    }
  }

  private disableDiscovery(): void {
    const discovery = this.discoverySocket;
    this.discoverySocket = undefined;
    this.discoveryEnabled = false;
    this.discoveryStatus = '未开启';
    this.discoveredDevices.clear();
    this.discoveryResponses.clear();
    if (discovery !== undefined) {
      try {
        void discovery.close().catch(() => undefined);
      } catch (error) {
      }
    }
    this.notify();
  }

  private handleDiscoveryMessage(discovery: socket.UDPSocket, value: socket.SocketMessageInfo): void {
    if (discovery !== this.discoverySocket || !this.discoveryEnabled) {
      return;
    }
    const message = decodeCrossDeviceDiscovery(value.message);
    if (message === undefined || message.type !== 'discover_request' || message.deviceKind !== 'phone') {
      return;
    }
    const address = value.remoteInfo.address;
    if (!isCrossDeviceIPv4(address) || value.remoteInfo.port < 1 || value.remoteInfo.port > 65535) {
      return;
    }
    const now = Date.now();
    const previous = this.discoveryResponses.get(address);
    if (previous !== undefined && now - previous < DISCOVERY_RESPONSE_INTERVAL_MS) {
      return;
    }
    if (!this.discoveryResponses.has(address) && this.discoveryResponses.size >= DISCOVERY_SOURCE_LIMIT) {
      return;
    }
    this.discoveryResponses.set(address, now);
    const name = safeCrossDeviceDiscoveryName(message.deviceName);
    this.discoveredDevices.set(address, { address, name, tcpPort: CROSS_DEVICE_PORT, lastSeen: now });
    if (this.discoveredDevices.size > DISCOVERY_DEVICE_LIMIT) {
      let oldestAddress = '';
      let oldestSeen = now;
      this.discoveredDevices.forEach((device: CrossDeviceDiscoveredDevice, key: string) => {
        if (device.lastSeen <= oldestSeen) {
          oldestSeen = device.lastSeen;
          oldestAddress = key;
        }
      });
      if (oldestAddress.length > 0) {
        this.discoveredDevices.delete(oldestAddress);
      }
    }
    const response: CrossDeviceDiscoveryMessage = {
      protocol: CROSS_DEVICE_DISCOVERY_PROTOCOL,
      version: CROSS_DEVICE_DISCOVERY_VERSION,
      type: 'discover_response',
      requestId: message.requestId,
      deviceKind: 'desktop',
      deviceName: 'Revolution III',
      tcpPort: CROSS_DEVICE_PORT
    };
    void discovery.send({
      data: encodeCrossDeviceDiscovery(response),
      address: { address, port: value.remoteInfo.port }
    }).catch(() => undefined);
    this.notify();
  }

  private discoveredDeviceList(): CrossDeviceDiscoveredDevice[] {
    return Array.from(this.discoveredDevices.values())
      .sort((left: CrossDeviceDiscoveredDevice, right: CrossDeviceDiscoveredDevice): number => {
        return right.lastSeen - left.lastSeen;
      })
      .slice(0, DISCOVERY_DEVICE_LIMIT);
  }

  private start(): void {
    if (this.server !== undefined || this.context === undefined) {
      return;
    }
    void this.loadPairingCode().then((code: string) => {
      this.pairingCode = code;
      this.listen();
    });
  }

  private async loadPairingCode(): Promise<string> {
    if (this.context === undefined) {
      return util.generateRandomUUID(true).slice(0, 8).toUpperCase();
    }
    try {
      const store = await preferences.getPreferences(this.context, PREFERENCES_NAME);
      this.store = store;
      const saved = await store.get('pairing_code', '');
      if (typeof saved === 'string' && saved.length >= 6) {
        return saved;
      }
      const generated = util.generateRandomUUID(true).replace(/-/g, '').slice(0, 8).toUpperCase();
      await store.put('pairing_code', generated);
      await store.flush();
      return generated;
    } catch (error) {
      return util.generateRandomUUID(true).replace(/-/g, '').slice(0, 8).toUpperCase();
    }
  }

  private rotatePairingCode(): void {
    const generated = util.generateRandomUUID(true).replace(/-/g, '').slice(0, 8).toUpperCase();
    this.pairingCode = generated;
    const store = this.store;
    if (store !== undefined) {
      void store.put('pairing_code', generated).then(async () => {
        await store.flush();
      }).catch(() => undefined);
    }
  }

  private listen(): void {
    const server = socket.constructTCPSocketServerInstance();
    this.server = server;
    server.on('connect', (client: socket.TCPSocketConnection) => {
      this.acceptClient(client);
    });
    server.on('error', () => {
      this.listening = false;
      this.status = '无线监听失败，请检查端口占用';
      this.notify();
    });
    void server.listen({ address: '0.0.0.0', port: CROSS_DEVICE_PORT }).then(() => {
      this.listening = true;
      this.status = `等待手机配对 · 端口 ${CROSS_DEVICE_PORT}`;
      this.notify();
    }).catch(() => {
      this.listening = false;
      this.status = '无线监听失败，请检查端口占用';
      this.notify();
    });
  }

  private acceptClient(client: socket.TCPSocketConnection): void {
    if (this.client !== undefined) {
      void this.sendAndClose(client, { type: 'result', ok: false, message: '已有手机连接' });
      return;
    }
    this.client = client;
    this.decoder = new CrossDeviceFrameDecoder();
    this.paired = false;
    this.phoneName = '';
    this.apps = [];
    client.on('message', (value: socket.SocketMessageInfo) => {
      try {
        const frames: ProtocolFrame[] = this.decoder.push(value.message);
        frames.forEach((frame: ProtocolFrame) => this.handleFrame(client, frame));
      } catch (error) {
        this.rejectClient('无线数据格式无效');
      }
    });
    client.on('close', () => this.disconnectClient(client));
    client.on('error', () => this.disconnectClient(client));
    this.pairingTimer = setTimeout(() => {
      this.pairingTimer = undefined;
      if (this.client === client && !this.paired) {
        void this.sendAndClose(client, { type: 'result', ok: false, message: '配对超时，请重新连接' });
        this.disconnectClient(client);
      }
    }, PAIRING_TIMEOUT_MS);
    this.status = '手机已连接，等待配对';
    this.notify();
  }

  private disconnectClient(client: socket.TCPSocketConnection): void {
    if (this.client !== client) {
      return;
    }
    this.clearPairingTimer();
    this.clientAddresses.delete(client);
    this.client = undefined;
    this.paired = false;
    this.phoneName = '';
    this.apps = [];
    this.status = `等待手机配对 · 端口 ${CROSS_DEVICE_PORT}`;
    this.discardIncomingFile();
    this.failPendingAcks('手机已断开');
    this.notify();
    try {
      void client.close().catch(() => undefined);
    } catch (error) {
    }
  }

  private clearPairingTimer(): void {
    if (this.pairingTimer !== undefined) {
      clearTimeout(this.pairingTimer);
      this.pairingTimer = undefined;
    }
  }

  private rejectClient(message: string): void {
    const client = this.client;
    this.clearPairingTimer();
    this.discardIncomingFile();
    if (client !== undefined) {
      void this.sendAndClose(client, { type: 'result', ok: false, message });
    }
  }

  private handleFrame(client: socket.TCPSocketConnection, frame: ProtocolFrame): void {
    if (client !== this.client) {
      return;
    }
    if (frame.kind === 'binary') {
      if (!this.paired) {
        this.rejectClient('设备尚未配对');
        return;
      }
      this.receiveFileChunk(frame.data || new Uint8Array(0));
      return;
    }
    const message: CrossDeviceMessage = frame.message || { type: '' };
    if (message.type === 'pair') {
      void this.handlePair(client, message).catch(() => {
        if (this.client === client) {
          this.rejectClient('无法验证配对来源');
        }
      });
      return;
    }
    if (!this.paired) {
      this.sendQuietly({ type: 'result', ok: false, requestId: message.requestId, message: '设备尚未配对' });
      return;
    }
    if (message.type === 'apps') {
      this.receiveApps(message);
    } else if (message.type === 'result') {
      this.receiveResult(message);
    } else if (message.type === 'file_begin') {
      this.beginIncomingFile(message);
    } else if (message.type === 'file_end') {
      this.finishIncomingFile(message);
    }
  }

  private async handlePair(client: socket.TCPSocketConnection, message: CrossDeviceMessage): Promise<void> {
    const address = await this.getClientAddress(client);
    if (client !== this.client) {
      return;
    }
    const now = Date.now();
    this.pairFailures.forEach((failure: PairFailures, source: string) => {
      if (failure.resetAt <= now) {
        this.pairFailures.delete(source);
      }
    });
    const failure = this.pairFailures.get(address);
    if (failure !== undefined && now < failure.retryAfter) {
      this.rejectClient('配对尝试过于频繁，请稍后重试');
      return;
    }
    if (message.token !== this.pairingCode) {
      const count = (failure === undefined ? 0 : failure.count) + 1;
      this.pairFailures.set(address, {
        count,
        retryAfter: count >= MAX_PAIR_FAILURES ? now + PAIR_RETRY_DELAY_MS : 0,
        resetAt: now + PAIR_RETRY_DELAY_MS
      });
      this.rejectClient('配对码不正确');
      return;
    }
    this.pairFailures.delete(address);
    this.clearPairingTimer();
    this.paired = true;
    this.phoneName = (message.deviceName || 'Revolution 手机').trim().slice(0, 80) || 'Revolution 手机';
    this.rotatePairingCode();
    this.sendQuietly({ type: 'paired', ok: true, desktopName: 'Revolution III', pairingCode: this.pairingCode });
    this.status = `已连接 ${this.phoneName}`;
    this.notify();
  }

  private async getClientAddress(client: socket.TCPSocketConnection): Promise<string> {
    const cached = this.clientAddresses.get(client);
    if (cached !== undefined && !cached.startsWith('unresolved:')) {
      return cached;
    }
    const fallback = cached || `unresolved:${++this.clientSequence}`;
    this.clientAddresses.set(client, fallback);
    try {
      const remote = await client.getRemoteAddress();
      const address = typeof remote.address === 'string' ? remote.address.trim() : '';
      if (client === this.client && address.length > 0 && address.length <= 64) {
        this.clientAddresses.set(client, address);
        return address;
      }
    } catch (error) {
    }
    return fallback;
  }

  private receiveApps(message: CrossDeviceMessage): void {
    const apps = message.apps || [];
    this.apps = apps.slice(0, 512).filter((app: CrossDeviceApp): boolean => {
      return app !== undefined && app !== null &&
        typeof app.bundleName === 'string' && app.bundleName.length > 0 &&
        typeof app.abilityName === 'string' && app.abilityName.length > 0 &&
        typeof app.moduleName === 'string' && app.moduleName.length > 0 &&
        typeof app.name === 'string';
    });
    if (message.ok === false) {
      this.status = message.message || '无法读取手机应用';
    } else {
      this.status = `已获取 ${this.apps.length} 个手机应用`;
    }
    this.notify();
  }

  private receiveResult(message: CrossDeviceMessage): void {
    if (this.settleAck(message)) {
      return;
    }
    this.status = message.message || (message.ok === false ? '手机操作失败' : '手机操作完成');
    this.notify();
  }

  private beginIncomingFile(message: CrossDeviceMessage): void {
    const requestId = message.requestId || '';
    if (this.context === undefined || this.incomingFile !== undefined || requestId.length === 0 || requestId.length > 128) {
      this.sendQuietly({ type: 'result', requestId, stage: 'file_begin', ok: false, message: '当前无法接收文件' });
      return;
    }
    const fileSize = message.fileSize;
    if (fileSize === undefined || !Number.isInteger(fileSize) || fileSize <= 0 || fileSize > CROSS_DEVICE_MAX_FRAME_BYTES) {
      this.sendQuietly({ type: 'result', requestId, stage: 'file_begin', ok: false, message: '文件大小不受支持' });
      return;
    }
    try {
      const directory = `${this.context.cacheDir}/revolution-inbox`;
      if (!fs.accessSync(directory)) {
        fs.mkdirSync(directory);
      }
      const fileName = safeCrossDeviceFileName(message.fileName || 'phone-file.bin');
      const transferId = util.generateRandomUUID(true);
      const path = `${directory}/.${fileName}.${transferId}.part`;
      const finalPath = `${directory}/${fileName}.${transferId}`;
      const file = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.NOFOLLOW);
      this.incomingFile = {
        requestId,
        id: transferId,
        name: fileName,
        path,
        finalPath,
        expectedSize: fileSize,
        receivedSize: 0,
        file
      };
      this.armIncomingTimeout();
      this.sendQuietly({ type: 'result', requestId, stage: 'file_begin', ok: true, message: '可以发送文件' });
    } catch (error) {
      this.sendQuietly({ type: 'result', requestId, stage: 'file_begin', ok: false, message: '无法创建接收文件' });
    }
  }

  private receiveFileChunk(chunk: Uint8Array): void {
    const incoming: IncomingFile | undefined = this.incomingFile;
    if (incoming === undefined) {
      this.sendQuietly({ type: 'result', stage: 'file_end', ok: false, message: '文件传输尚未开始' });
      return;
    }
    if (chunk.byteLength === 0 || chunk.byteLength > CROSS_DEVICE_MAX_CHUNK_BYTES ||
      chunk.byteLength > incoming.expectedSize - incoming.receivedSize) {
      this.failIncomingFile('文件分块超过声明大小');
      return;
    }
    try {
      const buffer = chunk.buffer.slice(chunk.byteOffset, chunk.byteOffset + chunk.byteLength) as ArrayBuffer;
      let written = 0;
      while (written < chunk.byteLength) {
        const count = fs.writeSync(incoming.file.fd, buffer.slice(written) as ArrayBuffer);
        if (count <= 0) {
          throw new Error('文件写入中断');
        }
        written += count;
      }
      incoming.receivedSize += chunk.byteLength;
      this.armIncomingTimeout();
    } catch (error) {
      this.failIncomingFile('文件写入失败');
    }
  }

  private finishIncomingFile(message: CrossDeviceMessage): void {
    const incoming: IncomingFile | undefined = this.incomingFile;
    if (incoming === undefined || (message.requestId && message.requestId !== incoming.requestId)) {
      this.sendQuietly({ type: 'result', requestId: message.requestId, stage: 'file_end', ok: false, message: '没有待完成的文件' });
      return;
    }
    this.clearIncomingTimeout();
    try {
      fs.closeSync(incoming.file);
      if (incoming.receivedSize !== incoming.expectedSize) {
        try {
          fs.unlinkSync(incoming.path);
        } catch (error) {
        }
        this.incomingFile = undefined;
        this.sendQuietly({
          type: 'result',
          requestId: message.requestId,
          stage: 'file_end',
          ok: false,
          message: '文件大小校验失败'
        });
        return;
      }
      fs.renameSync(incoming.path, incoming.finalPath);
      this.incomingFile = undefined;
      this.receivedPath = incoming.finalPath;
      this.receivedName = incoming.name;
      this.receivedId = incoming.id;
      this.lastTransfer = `已接收 ${this.receivedName}`;
      this.sendQuietly({
        type: 'result',
        requestId: message.requestId,
        stage: 'file_end',
        ok: true,
        savedPath: incoming.finalPath
      });
      this.status = this.lastTransfer;
      this.notify();
    } catch (error) {
      this.failIncomingFile('文件接收失败');
    }
  }

  private failIncomingFile(message: string): void {
    this.clearIncomingTimeout();
    const incoming: IncomingFile | undefined = this.incomingFile;
    if (incoming !== undefined) {
      try {
        fs.closeSync(incoming.file);
      } catch (error) {
      }
      try {
        fs.unlinkSync(incoming.path);
      } catch (error) {
      }
      this.incomingFile = undefined;
    }
    this.sendQuietly({
      type: 'result',
      requestId: incoming === undefined ? undefined : incoming.requestId,
      stage: 'file_end',
      ok: false,
      message
    });
  }

  private armIncomingTimeout(): void {
    this.clearIncomingTimeout();
    this.incomingTimer = setTimeout(() => {
      this.incomingTimer = undefined;
      this.failIncomingFile('文件接收超时');
    }, FILE_RECEIVE_TIMEOUT_MS);
  }

  private clearIncomingTimeout(): void {
    if (this.incomingTimer !== undefined) {
      clearTimeout(this.incomingTimer);
      this.incomingTimer = undefined;
    }
  }

  private discardIncomingFile(): void {
    this.clearIncomingTimeout();
    const incoming: IncomingFile | undefined = this.incomingFile;
    if (incoming === undefined) {
      return;
    }
    try {
      fs.closeSync(incoming.file);
    } catch (error) {
    }
    try {
      fs.unlinkSync(incoming.path);
    } catch (error) {
    }
    this.incomingFile = undefined;
  }

  private async sendSelectedFile(uri: string, fileName: string): Promise<void> {
    if (this.client === undefined || !this.paired) {
      throw new Error('请先配对手机');
    }
    const safeName = safeCrossDeviceFileName(fileName);
    const file = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    try {
      const stat = fs.statSync(file.fd);
      if (stat.size <= 0 || stat.size > CROSS_DEVICE_MAX_FRAME_BYTES) {
        throw new Error('文件大小不受支持');
      }
      const requestId = this.nextRequestId();
      await this.sendAndWaitAck(
        { type: 'file_send_begin', requestId, fileName: safeName, fileSize: stat.size },
        'file_begin',
        FILE_ACK_TIMEOUT_MS
      );
      const chunkSize = 1024 * 1024;
      let remaining = stat.size;
      while (remaining > 0) {
        const size = Math.min(chunkSize, remaining);
        const buffer = new ArrayBuffer(size);
        const read = fs.readSync(file.fd, buffer, { offset: stat.size - remaining, length: size });
        if (read <= 0) {
          throw new Error('文件读取失败');
        }
        await this.sendBuffer(encodeCrossDeviceBinary(buffer.slice(0, read) as ArrayBuffer));
        remaining -= read;
      }
      await this.sendAndWaitAck(
        { type: 'file_send_end', requestId },
        'file_end',
        FILE_FINAL_ACK_TIMEOUT_MS
      );
      this.status = `已发送 ${safeName}`;
      this.lastTransfer = this.status;
      this.notify();
    } catch (error) {
      const client = this.client;
      if (client !== undefined) {
        this.disconnectClient(client);
      }
      throw error;
    } finally {
      fs.closeSync(file);
    }
  }

  private sendQuietly(message: CrossDeviceMessage): void {
    void this.send(message).catch(() => undefined);
  }

  private send(message: CrossDeviceMessage): Promise<void> {
    if (this.client === undefined) {
      return Promise.resolve();
    }
    return this.sendBuffer(encodeCrossDeviceJson(message));
  }

  private sendBuffer(data: ArrayBuffer): Promise<void> {
    const client: socket.TCPSocketConnection | undefined = this.client;
    if (client === undefined) {
      return Promise.reject(new Error('手机已断开'));
    }
    const pending = this.outbound.then(async (): Promise<void> => {
      await client.send({ data });
    });
    this.outbound = pending.catch(() => undefined);
    return pending;
  }

  private async sendAndClose(client: socket.TCPSocketConnection, message: CrossDeviceMessage): Promise<void> {
    try {
      await client.send({ data: encodeCrossDeviceJson(message) });
    } catch (error) {
    } finally {
      try {
        await client.close();
      } catch (error) {
      }
    }
  }

  private settleAck(message: CrossDeviceMessage): boolean {
    if (message.stage === undefined || message.requestId === undefined) {
      return false;
    }
    const pending = this.pendingAcks.get(message.requestId);
    if (pending === undefined || pending.stage !== message.stage) {
      return false;
    }
    this.pendingAcks.delete(message.requestId);
    clearTimeout(pending.timer);
    if (message.ok === false) {
      pending.reject(new Error(message.message || '手机拒绝接收文件'));
    } else {
      pending.resolve(message);
    }
    return true;
  }

  private waitForAck(requestId: string, stage: string, timeoutMs: number): Promise<CrossDeviceMessage> {
    return new Promise<CrossDeviceMessage>((resolve: (message: CrossDeviceMessage) => void, reject: (error: Error) => void) => {
      const pending: PendingAck = { stage, resolve, reject, timer: 0 };
      pending.timer = setTimeout(() => {
        this.pendingAcks.delete(requestId);
        reject(new Error('手机未确认文件传输'));
        const client = this.client;
        if (client !== undefined) {
          this.disconnectClient(client);
        }
      }, timeoutMs);
      this.pendingAcks.set(requestId, pending);
    });
  }

  private sendAndWaitAck(message: CrossDeviceMessage, stage: string, timeoutMs: number): Promise<CrossDeviceMessage> {
    const requestId = message.requestId || '';
    if (requestId.length === 0) {
      return Promise.reject(new Error('文件传输标识无效'));
    }
    const acknowledgement = this.waitForAck(requestId, stage, timeoutMs);
    void acknowledgement.catch(() => undefined);
    return this.send(message).then(async (): Promise<CrossDeviceMessage> => {
      return await acknowledgement;
    }).catch((error: Error) => {
      const pending = this.pendingAcks.get(requestId);
      if (pending !== undefined) {
        this.pendingAcks.delete(requestId);
        clearTimeout(pending.timer);
        pending.reject(error);
      }
      throw error;
    });
  }

  private failPendingAcks(reason: string): void {
    this.pendingAcks.forEach((pending: PendingAck) => {
      clearTimeout(pending.timer);
      pending.reject(new Error(reason));
    });
    this.pendingAcks.clear();
  }

  private nextRequestId(): string {
    this.requestSequence += 1;
    return `${Date.now()}-${this.requestSequence}`;
  }

  private notify(): void {
    const snapshot = CrossDeviceService.getSnapshot();
    this.listeners.slice().forEach((listener: (snapshot: CrossDeviceSnapshot) => void) => listener(snapshot));
  }
}
