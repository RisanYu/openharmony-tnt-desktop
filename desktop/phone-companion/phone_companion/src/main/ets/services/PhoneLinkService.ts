import common from '@ohos.app.ability.common';
import fs from '@ohos.file.fs';
import socket from '@ohos.net.socket';
import preferences from '@ohos.data.preferences';
import util from '@ohos.util';
import launcherBundleManager from '@ohos.bundle.launcherBundleManager';
import { BusinessError } from '@ohos.base';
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

const CURRENT_USER_ID = -2;
const PREFERENCES_NAME = 'revolution_phone_link';
const FILE_ACK_TIMEOUT_MS = 15000;
const FILE_FINAL_ACK_TIMEOUT_MS = 120000;
const FILE_RECEIVE_TIMEOUT_MS = 30000;
const DISCOVERY_SEND_COUNT = 3;
const DISCOVERY_SEND_INTERVAL_MS = 800;
const DISCOVERY_DEVICE_LIMIT = 16;

export interface PhoneLinkSettings {
  address: string;
  token: string;
  deviceName: string;
  manualApps: CrossDeviceApp[];
}

export interface PhoneLinkSnapshot {
  connected: boolean;
  paired: boolean;
  desktopName: string;
  status: string;
  lastTransfer: string;
  receivedPath: string;
  receivedName: string;
  receivedId: string;
  settings: PhoneLinkSettings;
  discoveryScanning: boolean;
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

export class PhoneLinkService {
  private static service: PhoneLinkService = new PhoneLinkService();
  private context?: common.UIAbilityContext;
  private store?: preferences.Preferences;
  private client?: socket.TCPSocket;
  private decoder: CrossDeviceFrameDecoder = new CrossDeviceFrameDecoder();
  private paired: boolean = false;
  private desktopName: string = '';
  private status: string = '未连接';
  private lastTransfer: string = '';
  private receivedPath: string = '';
  private receivedName: string = '';
  private receivedId: string = '';
  private incomingFile?: IncomingFile;
  private incomingTimer?: number;
  private pendingAcks: Map<string, PendingAck> = new Map();
  private settings: PhoneLinkSettings = {
    address: '',
    token: '',
    deviceName: 'Revolution 手机',
    manualApps: []
  };
  private listeners: Array<(snapshot: PhoneLinkSnapshot) => void> = [];
  private outbound: Promise<void> = Promise.resolve();
  private transfer: Promise<void> = Promise.resolve();
  private requestSequence: number = 0;
  private discoverySocket?: socket.UDPSocket;
  private discoveryScanning: boolean = false;
  private discoveredDevices: Map<string, CrossDeviceDiscoveredDevice> = new Map();
  private discoveryRequestId: string = '';

  static initialize(context: common.UIAbilityContext): void {
    const service = PhoneLinkService.service;
    if (service.context === context) {
      return;
    }
    service.context = context;
    void service.loadSettings();
  }

  static getSnapshot(): PhoneLinkSnapshot {
    const service = PhoneLinkService.service;
    return {
      connected: service.client !== undefined,
      paired: service.paired,
      desktopName: service.desktopName,
      status: service.status,
      lastTransfer: service.lastTransfer,
      receivedPath: service.receivedPath,
      receivedName: service.receivedName,
      receivedId: service.receivedId,
      settings: {
        address: service.settings.address,
        token: service.settings.token,
        deviceName: service.settings.deviceName,
        manualApps: service.settings.manualApps.slice()
      },
      discoveryScanning: service.discoveryScanning,
      discoveredDevices: service.discoveredDeviceList()
    };
  }

  static addListener(listener: (snapshot: PhoneLinkSnapshot) => void): void {
    PhoneLinkService.service.listeners.push(listener);
    listener(PhoneLinkService.getSnapshot());
  }

  static removeListener(listener: (snapshot: PhoneLinkSnapshot) => void): void {
    const service = PhoneLinkService.service;
    const index = service.listeners.indexOf(listener);
    if (index >= 0) {
      service.listeners.splice(index, 1);
    }
  }

  static async discoverDesktops(): Promise<void> {
    const service = PhoneLinkService.service;
    if (service.context === undefined) {
      throw new Error('手机伴端尚未初始化');
    }
    if (service.discoveryScanning) {
      return;
    }
    service.stopDiscovery();
    service.discoveredDevices.clear();
    service.discoveryScanning = true;
    service.discoveryRequestId = util.generateRandomUUID(true);
    service.status = '正在发现局域网电脑…';
    service.notify();
    const discovery = socket.constructUDPSocketInstance();
    service.discoverySocket = discovery;
    discovery.on('message', (value: socket.SocketMessageInfo) => service.handleDiscoveryMessage(discovery, value));
    discovery.on('error', () => {
      if (service.discoverySocket !== discovery) {
        return;
      }
      service.discoverySocket = undefined;
      service.discoveryScanning = false;
      service.status = '局域网发现失败，可手动输入电脑 IP';
      service.notify();
    });
    try {
      await discovery.bind({ address: '0.0.0.0', port: 0 });
      if (service.discoverySocket !== discovery) {
        return;
      }
      await discovery.setExtraOptions({ broadcast: true });
      const request: CrossDeviceDiscoveryMessage = {
        protocol: CROSS_DEVICE_DISCOVERY_PROTOCOL,
        version: CROSS_DEVICE_DISCOVERY_VERSION,
        type: 'discover_request',
        requestId: service.discoveryRequestId,
        deviceKind: 'phone',
        deviceName: safeCrossDeviceDiscoveryName(service.settings.deviceName),
        tcpPort: CROSS_DEVICE_PORT
      };
      const data = encodeCrossDeviceDiscovery(request);
      for (let index = 0; index < DISCOVERY_SEND_COUNT; index++) {
        if (service.discoverySocket !== discovery) {
          return;
        }
        try {
          await discovery.send({
            data,
            address: { address: '255.255.255.255', port: CROSS_DEVICE_DISCOVERY_PORT }
          });
        } catch (error) {
          if (service.discoverySocket === discovery) {
            throw new Error('无法发送局域网发现请求');
          }
          return;
        }
        if (index < DISCOVERY_SEND_COUNT - 1) {
          await service.wait(DISCOVERY_SEND_INTERVAL_MS);
        }
      }
      if (service.discoverySocket !== discovery) {
        return;
      }
      await service.wait(DISCOVERY_SEND_INTERVAL_MS * 2);
      if (service.discoverySocket !== discovery) {
        return;
      }
      service.stopDiscovery();
      const count = service.discoveredDevices.size;
      service.status = count > 0 ? `发现 ${count} 台电脑，请选择后输入配对码` : '未发现电脑，请确认桌面已开启局域网发现';
      service.notify();
    } catch (error) {
      if (service.discoverySocket === discovery) {
        service.stopDiscovery();
        service.status = error instanceof Error ? error.message : '局域网发现失败';
        service.notify();
      }
      throw error;
    }
  }

  private stopDiscovery(): void {
    const discovery = this.discoverySocket;
    this.discoverySocket = undefined;
    this.discoveryScanning = false;
    if (discovery !== undefined) {
      try {
        void discovery.close().catch(() => undefined);
      } catch (error) {
      }
    }
  }

  private handleDiscoveryMessage(discovery: socket.UDPSocket, value: socket.SocketMessageInfo): void {
    if (discovery !== this.discoverySocket || !this.discoveryScanning) {
      return;
    }
    const message = decodeCrossDeviceDiscovery(value.message);
    const address = value.remoteInfo.address;
    if (message === undefined || message.type !== 'discover_response' || message.deviceKind !== 'desktop' ||
      message.requestId !== this.discoveryRequestId || message.tcpPort !== CROSS_DEVICE_PORT || !isCrossDeviceIPv4(address)) {
      return;
    }
    this.discoveredDevices.set(address, {
      address,
      name: safeCrossDeviceDiscoveryName(message.deviceName),
      tcpPort: CROSS_DEVICE_PORT,
      lastSeen: Date.now()
    });
    if (this.discoveredDevices.size > DISCOVERY_DEVICE_LIMIT) {
      let oldestAddress = '';
      let oldestSeen = Date.now();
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
    this.status = `已发现 ${message.deviceName}`;
    this.notify();
  }

  private discoveredDeviceList(): CrossDeviceDiscoveredDevice[] {
    return Array.from(this.discoveredDevices.values())
      .sort((left: CrossDeviceDiscoveredDevice, right: CrossDeviceDiscoveredDevice): number => {
        return right.lastSeen - left.lastSeen;
      })
      .slice(0, DISCOVERY_DEVICE_LIMIT);
  }

  private wait(milliseconds: number): Promise<void> {
    return new Promise<void>((resolve: () => void) => {
      setTimeout(resolve, milliseconds);
    });
  }

  static async connect(address: string, token: string, deviceName: string): Promise<void> {
    const service = PhoneLinkService.service;
    const host = address.trim();
    const pairingToken = token.trim();
    const name = deviceName.trim().slice(0, 80) || 'Revolution 手机';
    if (host.length === 0 || host.length > 255 || /\s/.test(host)) {
      throw new Error('请输入有效的电脑 IP 地址');
    }
    if (pairingToken.length < 6 || pairingToken.length > 64 || /\s/.test(pairingToken)) {
      throw new Error('请输入桌面显示的配对码');
    }
    if (service.context === undefined) {
      throw new Error('手机伴端尚未初始化');
    }
    service.settings.address = host;
    service.settings.token = pairingToken;
    service.settings.deviceName = name;
    service.stopDiscovery();
    await service.saveSettings();
    service.detachClient();
    const client = socket.constructTCPSocketInstance();
    service.client = client;
    service.decoder = new CrossDeviceFrameDecoder();
    service.paired = false;
    service.desktopName = '';
    service.status = '正在连接电脑…';
    service.notify();
    client.on('message', (value: socket.SocketMessageInfo) => service.handleMessage(client, value));
    client.on('close', () => service.disconnectClient(client, '连接已断开'));
    client.on('error', (error: BusinessError) => {
      service.disconnectClient(client, error.message || '无线连接失败');
    });
    try {
      await client.connect({
        address: { address: host, port: CROSS_DEVICE_PORT },
        timeout: 8000
      });
    } catch (error) {
      service.disconnectClient(client, '无法连接电脑，请检查 IP、局域网与桌面监听');
      throw error;
    }
    await service.send({
      type: 'pair',
      token: pairingToken,
      deviceName: name
    }, client);
    if (service.client === client && !service.paired) {
      service.status = '已连接，等待桌面确认配对';
      service.notify();
    }
  }

  static disconnect(): void {
    const service = PhoneLinkService.service;
    const client = service.client;
    if (client !== undefined) {
      service.client = undefined;
      try {
        void client.close().catch(() => undefined);
      } catch (error) {
      }
    }
    service.paired = false;
    service.desktopName = '';
    service.discardIncomingFile();
    service.failPendingAcks('电脑已断开');
    service.status = '已断开连接';
    service.notify();
  }

  static shutdown(): void {
    PhoneLinkService.disconnect();
    PhoneLinkService.service.stopDiscovery();
    PhoneLinkService.service.discoveredDevices.clear();
    PhoneLinkService.service.listeners = [];
  }

  static setManualApps(apps: CrossDeviceApp[]): void {
    const service = PhoneLinkService.service;
    const cleaned: CrossDeviceApp[] = [];
    apps.slice(0, 64).forEach((app: CrossDeviceApp) => {
      if (app.bundleName.trim().length > 0 && app.abilityName.trim().length > 0 &&
        app.moduleName.trim().length > 0 && app.name.trim().length > 0) {
        cleaned.push({
          bundleName: app.bundleName.trim().slice(0, 255),
          abilityName: app.abilityName.trim().slice(0, 255),
          moduleName: app.moduleName.trim().slice(0, 255),
          name: app.name.trim().slice(0, 80)
        });
      }
    });
    service.settings.manualApps = cleaned;
    void service.saveSettings();
    service.status = `已保存 ${cleaned.length} 个手动应用`;
    service.notify();
  }

  static sendFile(uri: string, fileName: string): Promise<void> {
    const service = PhoneLinkService.service;
    if (service.context === undefined || service.client === undefined || !service.paired) {
      return Promise.reject(new Error('请先连接并配对电脑'));
    }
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
    const service = PhoneLinkService.service;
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

  private async loadSettings(): Promise<void> {
    if (this.context === undefined) {
      return;
    }
    try {
      const store = await preferences.getPreferences(this.context, PREFERENCES_NAME);
      this.store = store;
      const address = await store.get('address', '');
      const token = await store.get('token', '');
      const deviceName = await store.get('device_name', 'Revolution 手机');
      const savedApps = await store.get('manual_apps', '');
      this.settings.address = typeof address === 'string' ? address : '';
      this.settings.token = typeof token === 'string' ? token : '';
      this.settings.deviceName = typeof deviceName === 'string' && deviceName.length > 0
        ? deviceName
        : 'Revolution 手机';
      if (typeof savedApps === 'string' && savedApps.length > 0) {
        const parsed = JSON.parse(savedApps) as CrossDeviceApp[];
        if (Array.isArray(parsed)) {
          this.settings.manualApps = parsed.filter((app: CrossDeviceApp): boolean => {
            return app !== undefined && app !== null &&
              typeof app.bundleName === 'string' && app.bundleName.length > 0 &&
              typeof app.abilityName === 'string' && app.abilityName.length > 0 &&
              typeof app.moduleName === 'string' && app.moduleName.length > 0 &&
              typeof app.name === 'string';
          }).slice(0, 64);
        }
      }
    } catch (error) {
      this.status = '无法读取本机连接设置';
    }
    this.notify();
  }

  private async saveSettings(): Promise<void> {
    if (this.context === undefined) {
      return;
    }
    try {
      const store = this.store || await preferences.getPreferences(this.context, PREFERENCES_NAME);
      this.store = store;
      await store.put('address', this.settings.address);
      await store.put('token', this.settings.token);
      await store.put('device_name', this.settings.deviceName);
      await store.put('manual_apps', JSON.stringify(this.settings.manualApps));
      await store.flush();
    } catch (error) {
      this.status = '连接设置仅本次有效';
      this.notify();
    }
  }

  private handleMessage(client: socket.TCPSocket, value: socket.SocketMessageInfo): void {
    if (client !== this.client) {
      return;
    }
    try {
      const frames = this.decoder.push(value.message);
      frames.forEach((frame: ProtocolFrame) => {
        void this.handleFrame(client, frame).catch((error: Error) => {
          if (client === this.client) {
            this.failCommand(error.message || '手机操作失败');
          }
        });
      });
    } catch (error) {
      this.disconnectClient(client, '桌面发送了无效的无线数据');
    }
  }

  private async handleFrame(client: socket.TCPSocket, frame: ProtocolFrame): Promise<void> {
    if (client !== this.client) {
      return;
    }
    if (frame.kind === 'binary') {
      if (!this.paired) {
        this.disconnectClient(client, '设备尚未配对');
        return;
      }
      this.receiveFileChunk(frame.data || new Uint8Array(0));
      return;
    }
    const message = frame.message || { type: '' };
    if (message.type === 'paired') {
      if (message.ok === false) {
        this.disconnectClient(client, message.message || '配对被拒绝');
        return;
      }
      this.paired = true;
      this.desktopName = message.desktopName || 'Revolution III';
      if (message.pairingCode !== undefined && message.pairingCode.length >= 6 &&
        message.pairingCode.length <= 64 && !/\s/.test(message.pairingCode)) {
        this.settings.token = message.pairingCode;
        void this.saveSettings();
      }
      this.status = `已配对 ${this.desktopName}`;
      this.notify();
      return;
    }
    if (!this.paired) {
      if (message.type === 'result' && message.ok === false) {
        this.disconnectClient(client, message.message || '配对被拒绝');
      } else {
        this.sendQuietly({ type: 'result', requestId: message.requestId, ok: false, message: '手机尚未配对' });
        this.disconnectClient(client, '设备尚未配对');
      }
      return;
    }
    if (message.type === 'apps_request') {
      await this.respondApps(client, message);
    } else if (message.type === 'launch') {
      await this.launchApp(client, message);
    } else if (message.type === 'file_send_begin') {
      this.beginIncomingFile(message);
    } else if (message.type === 'file_send_end') {
      this.finishIncomingFile(message);
    } else if (message.type === 'result') {
      if (!this.settleAck(message)) {
        this.status = message.message || (message.ok === false ? '电脑操作失败' : '电脑操作完成');
        this.notify();
      }
    }
  }

  private async respondApps(client: socket.TCPSocket, message: CrossDeviceMessage): Promise<void> {
    let apps: CrossDeviceApp[] = [];
    let fallbackMessage = '';
    try {
      apps = await this.readSystemApps();
    } catch (error) {
      fallbackMessage = '自动枚举不可用，已返回手动应用清单';
    }
    if (client !== this.client || !this.paired) {
      return;
    }
    if (apps.length === 0 && this.settings.manualApps.length > 0) {
      apps = this.settings.manualApps.slice();
      fallbackMessage = '自动枚举不可用，已返回手动应用清单';
    }
    if (apps.length === 0) {
      await this.send({
        type: 'apps',
        requestId: message.requestId,
        ok: false,
        apps: [],
        message: '自动枚举需要系统签名与 GET_BUNDLE_INFO_PRIVILEGED，请在手机伴端添加手动应用'
      }, client);
      if (client !== this.client) {
        return;
      }
      this.status = '手机应用枚举需要系统权限';
      this.notify();
      return;
    }
    await this.send({
      type: 'apps',
      requestId: message.requestId,
      ok: true,
      apps,
      message: fallbackMessage
    }, client);
    if (client !== this.client) {
      return;
    }
    this.status = fallbackMessage.length > 0 ? fallbackMessage : `已向电脑提供 ${apps.length} 个应用`;
    this.notify();
  }

  private async readSystemApps(): Promise<CrossDeviceApp[]> {
    const infos = await launcherBundleManager.getAllLauncherAbilityInfo(CURRENT_USER_ID);
    const apps: CrossDeviceApp[] = [];
    for (let index = 0; index < infos.length && apps.length < 512; index++) {
      const info = infos[index];
      const element = info.elementName;
      if (element.bundleName.length === 0 || !element.abilityName || !element.moduleName) {
        continue;
      }
      apps.push({
        bundleName: element.bundleName,
        abilityName: element.abilityName,
        moduleName: element.moduleName,
        name: info.applicationInfo.label || element.abilityName
      });
    }
    return apps;
  }

  private async launchApp(client: socket.TCPSocket, message: CrossDeviceMessage): Promise<void> {
    const bundleName = message.bundleName || '';
    const abilityName = message.abilityName || '';
    const moduleName = message.moduleName || '';
    if (this.context === undefined || bundleName.length === 0 || abilityName.length === 0 || moduleName.length === 0) {
      await this.send({
        type: 'result',
        requestId: message.requestId,
        ok: false,
        message: '应用启动信息不完整'
      }, client);
      return;
    }
    try {
      await this.context.startAbility({ bundleName, abilityName, moduleName });
      if (client !== this.client || !this.paired) {
        return;
      }
      await this.send({
        type: 'result',
        requestId: message.requestId,
        ok: true,
        message: `已请求打开 ${abilityName}`
      }, client);
      if (client !== this.client) {
        return;
      }
      this.status = `已请求打开 ${abilityName}`;
    } catch (error) {
      if (client !== this.client || !this.paired) {
        return;
      }
      await this.send({
        type: 'result',
        requestId: message.requestId,
        ok: false,
        message: '手机拒绝启动该应用，请检查目标能力是否可导出'
      }, client);
      if (client === this.client) {
        this.status = '手机应用启动失败';
      }
    }
    if (client === this.client) {
      this.notify();
    }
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
      const directory = `${this.context.cacheDir}/revolution-tnt`;
      if (!fs.accessSync(directory)) {
        fs.mkdirSync(directory);
      }
      const fileName = safeCrossDeviceFileName(message.fileName || 'desktop-file.bin');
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
    const incoming = this.incomingFile;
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
    const incoming = this.incomingFile;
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
      this.sendQuietly({ type: 'result', requestId: message.requestId, stage: 'file_end', ok: true, savedPath: incoming.finalPath });
      this.status = this.lastTransfer;
      this.notify();
    } catch (error) {
      this.failIncomingFile('文件接收失败');
    }
  }

  private failIncomingFile(message: string): void {
    this.clearIncomingTimeout();
    const incoming = this.incomingFile;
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
    const requestId = incoming === undefined ? undefined : incoming.requestId;
    this.sendQuietly({ type: 'result', requestId, stage: 'file_end', ok: false, message });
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
    const incoming = this.incomingFile;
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
    const safeName = safeCrossDeviceFileName(fileName);
    const file = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    try {
      const stat = fs.statSync(file.fd);
      if (stat.size <= 0 || stat.size > CROSS_DEVICE_MAX_FRAME_BYTES) {
        throw new Error('文件大小不受支持');
      }
      const requestId = this.nextRequestId();
      await this.sendAndWaitAck({ type: 'file_begin', requestId, fileName: safeName, fileSize: stat.size }, 'file_begin', FILE_ACK_TIMEOUT_MS);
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
      await this.sendAndWaitAck({ type: 'file_end', requestId }, 'file_end', FILE_FINAL_ACK_TIMEOUT_MS);
      this.status = `已发送 ${safeName}`;
      this.lastTransfer = this.status;
      this.notify();
    } catch (error) {
      const client = this.client;
      if (client !== undefined) {
        this.disconnectClient(client, error.message || '文件发送失败');
      }
      throw error;
    } finally {
      fs.closeSync(file);
    }
  }

  private disconnectClient(client: socket.TCPSocket, reason: string): void {
    if (client !== this.client) {
      return;
    }
    this.client = undefined;
    this.paired = false;
    this.desktopName = '';
    this.discardIncomingFile();
    this.failPendingAcks(reason);
    this.status = reason;
    this.notify();
    try {
      void client.close().catch(() => undefined);
    } catch (error) {
    }
  }

  private detachClient(): void {
    const client = this.client;
    this.client = undefined;
    this.paired = false;
    this.desktopName = '';
    this.discardIncomingFile();
    this.failPendingAcks('电脑已断开');
    if (client !== undefined) {
      try {
        void client.close().catch(() => undefined);
      } catch (error) {
      }
    }
  }

  private failCommand(message: string): void {
    this.status = message;
    this.notify();
  }

  private sendQuietly(message: CrossDeviceMessage): void {
    void this.send(message).catch(() => undefined);
  }

  private send(message: CrossDeviceMessage, client?: socket.TCPSocket): Promise<void> {
    const target = client || this.client;
    if (target === undefined) {
      return Promise.resolve();
    }
    if (target !== this.client) {
      return Promise.reject(new Error('电脑已断开'));
    }
    return this.sendBuffer(encodeCrossDeviceJson(message), target);
  }

  private sendBuffer(data: ArrayBuffer, client?: socket.TCPSocket): Promise<void> {
    const target = client || this.client;
    if (target === undefined) {
      return Promise.reject(new Error('电脑已断开'));
    }
    if (target !== this.client) {
      return Promise.reject(new Error('电脑已断开'));
    }
    const pending = this.outbound.then(async (): Promise<void> => {
      if (target !== this.client) {
        throw new Error('电脑已断开');
      }
      await target.send({ data });
    });
    this.outbound = pending.catch(() => undefined);
    return pending;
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
      pending.reject(new Error(message.message || '电脑拒绝接收文件'));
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
        reject(new Error('电脑未确认文件传输'));
        const client = this.client;
        if (client !== undefined) {
          this.disconnectClient(client, '文件传输确认超时');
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
    const snapshot = PhoneLinkService.getSnapshot();
    this.listeners.slice().forEach((listener: (snapshot: PhoneLinkSnapshot) => void) => listener(snapshot));
  }
}
