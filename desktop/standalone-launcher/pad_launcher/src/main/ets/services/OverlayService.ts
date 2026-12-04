// SPDX-License-Identifier: Apache-2.0
// Background-safe helpers for the floating overlay windows. The desktop page
// stops painting while a float window is focused, so chat, transcription and
// note storage must not depend on that page's UI thread.

import preferences from '@ohos.data.preferences';
import http from '@ohos.net.http';
import fs from '@ohos.file.fs';
import common from '@ohos.app.ability.common';
import { BusinessError } from '@ohos.base';
import hilog from '@ohos.hilog';

export interface OverlayMessage {
  id: number;
  role: string;
  content: string;
}

export interface OverlayNote {
  id: number;
  text: string;
  time: string;
  done: boolean;
  important: boolean;
  category: number;
  audio: string;
}

export interface OverlayConfig {
  baseUrl: string;
  apiKey: string;
  model: string;
  systemPrompt: string;
  transcribeBase: string;
  transcribeModel: string;
  contextEnabled: boolean;
}

export interface OverlayChatResult {
  reply: string;
  error: string;
}

export const OVERLAY_NOTE_FILE = 'duo_flash_capsules.json';
export const OVERLAY_CONFIG_STORE = 'duo_ai_settings';

const DEFAULT_PROMPT =
  '你是 Revolution III 桌面里的 AI 助手，回答简洁、直接、可执行。优先使用中文。';

export function overlayMessageId(): number {
  return Date.now() * 1000 + Math.floor(Math.random() * 1000);
}

function stripSlash(url: string): string {
  return url.trim().replace(/\/+$/, '');
}

export class OverlayService {
  private static storePromise: Promise<preferences.Preferences> | undefined;

  static defaultConfig(): OverlayConfig {
    return {
      baseUrl: '',
      apiKey: '',
      model: 'gpt-4o-mini',
      systemPrompt: DEFAULT_PROMPT,
      transcribeBase: '',
      transcribeModel: 'whisper-1',
      contextEnabled: false
    };
  }

  private static openStore(ctx: common.Context): Promise<preferences.Preferences> {
    if (OverlayService.storePromise === undefined) {
      OverlayService.storePromise = preferences.getPreferences(ctx, OVERLAY_CONFIG_STORE);
    }
    return OverlayService.storePromise;
  }

  static async loadConfig(ctx: common.Context): Promise<OverlayConfig> {
    const config: OverlayConfig = OverlayService.defaultConfig();
    try {
      const store = await OverlayService.openStore(ctx);
      config.baseUrl = (await store.get('base_url', config.baseUrl)) as string;
      config.apiKey = (await store.get('api_key', config.apiKey)) as string;
      config.model = (await store.get('model', config.model)) as string;
      config.systemPrompt = (await store.get('system_prompt', config.systemPrompt)) as string;
      config.transcribeBase = (await store.get('transcribe_base', config.transcribeBase)) as string;
      config.transcribeModel = (await store.get('transcribe_model', config.transcribeModel)) as string;
      config.contextEnabled = (await store.get('context_enabled', config.contextEnabled)) as boolean;
    } catch (error) {
      hilog.warn(0x0000, 'R3OVL', 'loadConfig failed: %{public}s',
        (error as BusinessError).message || 'unknown');
    }
    return config;
  }

  static async saveConfig(ctx: common.Context, config: OverlayConfig): Promise<void> {
    const store = await OverlayService.openStore(ctx);
    await store.put('base_url', config.baseUrl);
    await store.put('api_key', config.apiKey);
    await store.put('model', config.model);
    await store.put('system_prompt', config.systemPrompt);
    await store.put('transcribe_base', config.transcribeBase);
    await store.put('transcribe_model', config.transcribeModel);
    await store.put('context_enabled', config.contextEnabled);
    await store.flush();
  }

  private static apiRoot(baseUrl: string): string {
    const trimmed = stripSlash(baseUrl);
    return trimmed.endsWith('/v1') ? trimmed : `${trimmed}/v1`;
  }

  static chat(config: OverlayConfig, history: OverlayMessage[], text: string): Promise<OverlayChatResult> {
    const content = text.trim().slice(0, 4000);
    if (content.length === 0) {
      return Promise.resolve({ reply: '', error: '' });
    }
    if (stripSlash(config.baseUrl).length === 0 || config.apiKey.trim().length === 0) {
      return Promise.resolve({ reply: '', error: '请先在设置里填写 API 地址和 Key' });
    }
    const request = http.createHttp();
    return new Promise<OverlayChatResult>((resolve) => {
      const messages: Record<string, string>[] = [];
      if (config.systemPrompt.trim().length > 0) {
        const systemMessage: Record<string, string> = {
          'role': 'system',
          'content': config.systemPrompt.trim()
        };
        messages.push(systemMessage);
      }
      for (const item of history.slice(-20)) {
        const historyMessage: Record<string, string> = { 'role': item.role, 'content': item.content };
        messages.push(historyMessage);
      }
      const userMessage: Record<string, string> = { 'role': 'user', 'content': content };
      messages.push(userMessage);
      const payloadRequest: ChatRequest = {
        model: config.model,
        stream: false,
        messages: messages
      };
      const payload = JSON.stringify(payloadRequest);
      request.request(`${OverlayService.apiRoot(config.baseUrl)}/chat/completions`, {
        method: http.RequestMethod.POST,
        header: {
          'Content-Type': 'application/json',
          'Authorization': `Bearer ${config.apiKey}`
        },
        extraData: payload,
        expectDataType: http.HttpDataType.STRING
      }).then((response) => {
        if (response.responseCode < 200 || response.responseCode >= 300) {
          resolve({ reply: '', error: `请求失败：HTTP ${response.responseCode}` });
          return;
        }
        try {
          const raw = typeof response.result === 'string' ? response.result : JSON.stringify(response.result);
          const parsed = JSON.parse(raw) as ChatCompletion;
          const reply = parsed.choices && parsed.choices.length > 0 ?
            (parsed.choices[0].message ? parsed.choices[0].message.content : '') : '';
          resolve({ reply: reply || '（没有返回内容）', error: '' });
        } catch (parseError) {
          resolve({ reply: '', error: '无法解析 AI 返回内容' });
        }
      }).catch((error: BusinessError) => {
        resolve({ reply: '', error: `请求失败：${error.message || '网络错误'}` });
      }).finally(() => {
        try {
          request.destroy();
        } catch (error) {
        }
      });
    });
  }

  static transcribeRoot(config: OverlayConfig): string {
    const local = stripSlash(config.transcribeBase);
    if (local.length > 0) {
      return OverlayService.apiRoot(local);
    }
    return OverlayService.apiRoot(config.baseUrl);
  }

  static transcribe(config: OverlayConfig, filePath: string): Promise<string> {
    const root = OverlayService.transcribeRoot(config);
    if (root === '/v1' || root.length === 0) {
      return Promise.resolve('');
    }
    const request = http.createHttp();
    return new Promise<string>((resolve, reject) => {
      const headers: Record<string, string> = {};
      if (config.apiKey.trim().length > 0) {
        headers['Authorization'] = `Bearer ${config.apiKey}`;
      }
      request.request(`${root}/audio/transcriptions`, {
        method: http.RequestMethod.POST,
        header: headers,
        multiFormDataList: [
          {
            name: 'file',
            contentType: 'audio/m4a',
            remoteFileName: 'voice.m4a',
            filePath: filePath
          },
          {
            name: 'model',
            contentType: 'text/plain',
            data: config.transcribeModel
          }
        ],
        expectDataType: http.HttpDataType.STRING
      }).then((response) => {
        if (response.responseCode < 200 || response.responseCode >= 300) {
          reject(new Error(`HTTP ${response.responseCode}`));
          return;
        }
        try {
          const raw = typeof response.result === 'string' ? response.result : JSON.stringify(response.result);
          const parsed = JSON.parse(raw) as TranscriptResult;
          resolve(parsed.text ? parsed.text.trim() : '');
        } catch (error) {
          reject(new Error('无法解析转写结果'));
        }
      }).catch((error: BusinessError) => {
        reject(new Error(error.message || '网络错误'));
      }).finally(() => {
        try {
          request.destroy();
        } catch (error) {
        }
      });
    });
  }

  static noteFile(ctx: common.Context): string {
    return `${ctx.filesDir}/${OVERLAY_NOTE_FILE}`;
  }

  static loadNotes(ctx: common.Context): OverlayNote[] {
    const notes: OverlayNote[] = [];
    try {
      const path = OverlayService.noteFile(ctx);
      if (!fs.accessSync(path)) {
        return notes;
      }
      const parsed = JSON.parse(fs.readTextSync(path)) as RawNote[];
      if (!Array.isArray(parsed)) {
        return notes;
      }
      for (const item of parsed) {
        if (item && typeof item.id === 'number' && typeof item.text === 'string') {
          notes.push({
            id: item.id,
            text: item.text,
            time: typeof item.createdAt === 'string' ? item.createdAt : '',
            done: item.done === true,
            important: item.important === true,
            category: typeof item.category === 'number' && item.category >= 0 && item.category <= 4
              ? Math.floor(item.category) : 0,
            audio: typeof item.audio === 'string' ? item.audio : ''
          });
        }
      }
    } catch (error) {
      hilog.warn(0x0000, 'R3OVL', 'loadNotes failed: %{public}s',
        (error as BusinessError).message || 'unknown');
    }
    return notes.slice(0, 100);
  }

  static saveNotes(ctx: common.Context, notes: OverlayNote[]): void {
    try {
      const raw: RawNote[] = [];
      for (const note of notes) {
        raw.push({
          id: note.id,
          text: note.text,
          createdAt: note.time,
          done: note.done,
          important: note.important,
          category: note.category,
          audio: note.audio
        });
      }
      const file = fs.openSync(OverlayService.noteFile(ctx),
        fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      try {
        fs.writeSync(file.fd, JSON.stringify(raw));
      } finally {
        fs.closeSync(file);
      }
    } catch (error) {
      hilog.warn(0x0000, 'R3OVL', 'saveNotes file failed: %{public}s',
        (error as BusinessError).message || 'unknown');
    }
    OverlayService.mirrorNotesToStore(ctx, notes);
  }

  // The desktop keeps its own capsule list in preferences; mirror writes here
  // so notes recorded from a float survive a launcher restart.
  private static mirrorNotesToStore(ctx: common.Context, notes: OverlayNote[]): void {
    OverlayService.openStoreByName(ctx, 'duo_flash_capsules').then(async (store) => {
      const previous = (await store.get('capsule_count', 0)) as number;
      const count = typeof previous === 'number' ? previous : 0;
      for (let index = 0; index < notes.length; index++) {
        const note = notes[index];
        const raw: RawNote = {
          id: note.id,
          text: note.text,
          createdAt: note.time,
          done: note.done,
          important: note.important,
          category: note.category,
          audio: note.audio
        };
        await store.put(`capsule_${index}`, JSON.stringify(raw));
      }
      for (let index = notes.length; index < count; index++) {
        await store.delete(`capsule_${index}`);
      }
      await store.put('capsule_count', notes.length);
      await store.flush();
    }).catch((error: BusinessError) => {
      hilog.warn(0x0000, 'R3OVL', 'saveNotes store failed: %{public}s',
        error.message || 'unknown');
    });
  }

  private static openStoreByName(ctx: common.Context, name: string): Promise<preferences.Preferences> {
    return preferences.getPreferences(ctx, name);
  }

  static addNote(ctx: common.Context, text: string): OverlayNote | undefined {
    return OverlayService.addNoteWithAudio(ctx, text, '', 0);
  }

  static addNoteWithAudio(ctx: common.Context, text: string, audio: string,
    category: number = 0): OverlayNote | undefined {
    const trimmed = text.trim().slice(0, 1000);
    if (trimmed.length === 0) {
      return undefined;
    }
    const note: OverlayNote = {
      id: Date.now(),
      text: trimmed,
      time: new Date().toISOString(),
      done: false,
      important: false,
      category: category >= 0 && category <= 4 ? Math.floor(category) : 0,
      audio: audio
    };
    const merged = [note].concat(OverlayService.loadNotes(ctx)).slice(0, 100);
    OverlayService.saveNotes(ctx, merged);
    return note;
  }
}

interface ChatRequest {
  model: string;
  stream: boolean;
  messages: Record<string, string>[];
}

interface ChatCompletionChoice {
  message?: { content?: string };
}

interface ChatCompletion {
  choices?: ChatCompletionChoice[];
}

interface TranscriptResult {
  text?: string;
}

interface RawNote {
  id: number;
  text: string;
  createdAt: string;
  done: boolean;
  important: boolean;
  category?: number;
  audio?: string;
}