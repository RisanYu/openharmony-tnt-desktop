import util from '@ohos.util';

export const CROSS_DEVICE_PORT = 18081;
export const CROSS_DEVICE_DISCOVERY_PORT = 18082;
export const CROSS_DEVICE_DISCOVERY_PROTOCOL = 'revolution-tnt';
export const CROSS_DEVICE_DISCOVERY_VERSION = 1;
export const CROSS_DEVICE_DISCOVERY_MAX_BYTES = 1024;
export const CROSS_DEVICE_MAX_FRAME_BYTES = 64 * 1024 * 1024;
export const CROSS_DEVICE_MAX_CONTROL_BYTES = 256 * 1024;
export const CROSS_DEVICE_MAX_CHUNK_BYTES = 1024 * 1024;

export interface CrossDeviceApp {
  bundleName: string;
  abilityName: string;
  moduleName: string;
  name: string;
}

export interface CrossDeviceMessage {
  type: string;
  requestId?: string;
  token?: string;
  pairingCode?: string;
  deviceName?: string;
  desktopName?: string;
  ok?: boolean;
  message?: string;
  apps?: CrossDeviceApp[];
  bundleName?: string;
  abilityName?: string;
  moduleName?: string;
  fileName?: string;
  fileSize?: number;
  savedPath?: string;
  stage?: 'file_begin' | 'file_end';
}

export interface CrossDeviceDiscoveryMessage {
  protocol: string;
  version: number;
  type: 'discover_request' | 'discover_response';
  requestId: string;
  deviceKind: 'desktop' | 'phone';
  deviceName: string;
  tcpPort?: number;
}

export interface CrossDeviceDiscoveredDevice {
  address: string;
  name: string;
  tcpPort: number;
  lastSeen: number;
}

export interface ProtocolFrame {
  kind: 'json' | 'binary';
  message?: CrossDeviceMessage;
  data?: Uint8Array;
}

export class CrossDeviceFrameDecoder {
  private header: Uint8Array = new Uint8Array(5);
  private headerLength: number = 0;
  private frameKind: number = 0;
  private payload?: Uint8Array;
  private payloadReceived: number = 0;

  push(chunk: ArrayBuffer): ProtocolFrame[] {
    const incoming = new Uint8Array(chunk);
    const frames: ProtocolFrame[] = [];
    let offset = 0;
    while (offset < incoming.length) {
      if (this.payload === undefined) {
        const count = Math.min(5 - this.headerLength, incoming.length - offset);
        this.header.set(incoming.subarray(offset, offset + count), this.headerLength);
        this.headerLength += count;
        offset += count;
        if (this.headerLength < 5) {
          break;
        }
        this.frameKind = this.header[0];
        if (this.frameKind !== 1 && this.frameKind !== 2) {
          throw new Error('无线 TNT 协议帧类型无效');
        }
        const view = new DataView(this.header.buffer, 1, 4);
        const length = view.getUint32(0, false);
        const maximum = this.frameKind === 1 ? CROSS_DEVICE_MAX_CONTROL_BYTES : CROSS_DEVICE_MAX_CHUNK_BYTES;
        if (length > maximum) {
          throw new Error('无线 TNT 数据帧超过大小限制');
        }
        this.payload = new Uint8Array(length);
        this.payloadReceived = 0;
        continue;
      }
      const payload = this.payload;
      const count = Math.min(payload.length - this.payloadReceived, incoming.length - offset);
      payload.set(incoming.subarray(offset, offset + count), this.payloadReceived);
      this.payloadReceived += count;
      offset += count;
      if (this.payloadReceived < payload.length) {
        break;
      }
      if (this.frameKind === 1) {
        const text = util.TextDecoder.create('utf-8', { ignoreBOM: true }).decode(payload);
        const message = JSON.parse(text) as CrossDeviceMessage;
        if (message === null || typeof message !== 'object' || typeof message.type !== 'string') {
          throw new Error('无线 TNT 控制帧无效');
        }
        frames.push({ kind: 'json', message });
      } else {
        frames.push({ kind: 'binary', data: payload });
      }
      this.resetFrame();
    }
    return frames;
  }

  private resetFrame(): void {
    this.headerLength = 0;
    this.frameKind = 0;
    this.payload = undefined;
    this.payloadReceived = 0;
  }
}

export function encodeCrossDeviceJson(message: CrossDeviceMessage): ArrayBuffer {
  const bytes = new util.TextEncoder('utf-8').encode(JSON.stringify(message));
  if (bytes.length > CROSS_DEVICE_MAX_CONTROL_BYTES) {
    throw new Error('无线 TNT 控制帧超过大小限制');
  }
  const output = new Uint8Array(5 + bytes.length);
  output[0] = 1;
  new DataView(output.buffer).setUint32(1, bytes.length, false);
  output.set(bytes, 5);
  return output.buffer;
}

export function encodeCrossDeviceBinary(data: ArrayBuffer): ArrayBuffer {
  const bytes = new Uint8Array(data);
  if (bytes.length > CROSS_DEVICE_MAX_CHUNK_BYTES) {
    throw new Error('无线 TNT 文件分块超过大小限制');
  }
  const output = new Uint8Array(5 + bytes.length);
  output[0] = 2;
  new DataView(output.buffer).setUint32(1, bytes.length, false);
  output.set(bytes, 5);
  return output.buffer;
}

export function encodeCrossDeviceDiscovery(message: CrossDeviceDiscoveryMessage): ArrayBuffer {
  const bytes = new util.TextEncoder('utf-8').encode(JSON.stringify(message));
  if (bytes.length > CROSS_DEVICE_DISCOVERY_MAX_BYTES) {
    throw new Error('无线 TNT 发现数据超过大小限制');
  }
  return bytes.buffer as ArrayBuffer;
}

export function decodeCrossDeviceDiscovery(data: ArrayBuffer): CrossDeviceDiscoveryMessage | undefined {
  if (data.byteLength === 0 || data.byteLength > CROSS_DEVICE_DISCOVERY_MAX_BYTES) {
    return undefined;
  }
  try {
    const text = util.TextDecoder.create('utf-8', { ignoreBOM: true }).decode(new Uint8Array(data));
    const message = JSON.parse(text) as CrossDeviceDiscoveryMessage;
    if (message === null || typeof message !== 'object' ||
      message.protocol !== CROSS_DEVICE_DISCOVERY_PROTOCOL || message.version !== CROSS_DEVICE_DISCOVERY_VERSION ||
      (message.type !== 'discover_request' && message.type !== 'discover_response') ||
      typeof message.requestId !== 'string' || message.requestId.length === 0 || message.requestId.length > 64 ||
      /\s/.test(message.requestId) || (message.deviceKind !== 'desktop' && message.deviceKind !== 'phone') ||
      typeof message.deviceName !== 'string' || message.deviceName.length === 0 || message.deviceName.length > 80 ||
      /[\u0000-\u001f\u007f]/.test(message.deviceName)) {
      return undefined;
    }
    if (message.tcpPort !== undefined &&
      (!Number.isInteger(message.tcpPort) || message.tcpPort < 1 || message.tcpPort > 65535)) {
      return undefined;
    }
    return message;
  } catch (error) {
    return undefined;
  }
}

export function isCrossDeviceIPv4(address: string): boolean {
  const parts = address.split('.');
  return parts.length === 4 && parts.every((part: string): boolean => {
    return /^\d{1,3}$/.test(part) && Number(part) <= 255;
  });
}

export function safeCrossDeviceDiscoveryName(name: string): string {
  const cleaned = name.replace(/[\u0000-\u001f\u007f]/g, '_').trim().slice(0, 80);
  return cleaned.length > 0 ? cleaned : 'Revolution 设备';
}

export function safeCrossDeviceFileName(name: string): string {
  const base = name.split(/[\\/]/).pop() || 'transfer.bin';
  const cleaned = base.replace(/[^A-Za-z0-9._\-\u4e00-\u9fff]/g, '_').slice(0, 120);
  return cleaned.length > 0 && cleaned !== '.' && cleaned !== '..' ? cleaned : 'transfer.bin';
}
