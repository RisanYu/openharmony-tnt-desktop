// SPDX-License-Identifier: Apache-2.0
import app from '@system.app';
import missionManager from '@ohos.app.ability.missionManager';
import preferences from '@ohos.data.preferences';
import http from '@ohos.net.http';
import media from '@ohos.multimedia.media';
import fs from '@ohos.file.fs';
import util from '@ohos.util';
import abilityAccessCtrl from '@ohos.abilityAccessCtrl';
import picker from '@ohos.file.picker';
import pasteboard from '@ohos.pasteboard';
import { KeyCode } from '@ohos.multimodalInput.keyCode';
import { BusinessError } from '@ohos.base';
import UDC from '@ohos.data.unifiedDataChannel';
import UTD from '@ohos.data.uniformTypeDescriptor';
import { AppDescriptor, DesktopServices } from "../services/DesktopServices";
import { CrossDeviceService, CrossDeviceSnapshot } from '../services/CrossDeviceService';
import { CrossDeviceApp, CrossDeviceDiscoveredDevice } from '../services/CrossDeviceProtocol';
import {
  AgentContextConfig,
  AgentPermissionMode,
  WorkspaceContext,
  WorkspaceContextService
} from '../services/WorkspaceContextService';

type DesktopTab = 'workspace' | 'apps' | 'tasks';

interface DesktopApp {
  key: string;
  bundleName: string;
  abilityName: string;
  moduleName: string;
  name: string;
  system: boolean;
  iconId: number;
}

interface DesktopTask {
  key: string;
  appKey: string;
  launchedAt: number;
  missionId?: number;
  locked?: boolean;
  unclearable?: boolean;
}

interface DesktopRecent {
  app: DesktopApp;
  task: DesktopTask;
}

interface QuickNote {
  id: number;
  text: string;
  createdAt: string;
  updatedAt?: string;
  done?: boolean;
  important?: boolean;
}

type AiProviderId = 'openai' | 'qwen' | 'deepseek' | 'custom';

interface AiProvider {
  id: AiProviderId;
  name: string;
  baseUrl: string;
  model: string;
  voice: boolean;
}

interface AiConfig {
  provider: AiProviderId;
  baseUrl: string;
  apiKey: string;
  model: string;
  systemPrompt: string;
  stream: boolean;
  voiceReply: boolean;
  transcribeModel: string;
  ttsModel: string;
  ttsVoice: string;
  contextEnabled: boolean;
  permissionMode: AgentPermissionMode;
  workspacePath: string;
}

interface CollectedAiContext {
  prompt: string;
  context: WorkspaceContext;
}

interface AiMessage {
  id: number;
  role: 'user' | 'assistant';
  content: string;
  createdAt: number;
}

interface AiChoice {
  delta?: AiDelta;
  message?: AiMessagePayload;
}

interface AiDelta {
  content?: string;
}

interface AiMessagePayload {
  content?: string;
}

interface AiStreamChunk {
  choices?: AiChoice[];
}

interface AiTranscript {
  text?: string;
}

interface StoredTask {
  key: string;
  appKey: string;
  launchedAt: number;
}

interface AiWireMessage {
  role: string;
  content: string;
}

const CTO_SYSTEM_PROMPT = [
  '你是 Revolution III 的首席技术官（CTO）与技术决策搭档。',
  '先判断问题所属层级：产品目标、系统架构、性能、兼容性、安全、交互或工程交付。',
  '用简洁中文回答，先给结论，再列关键难点、风险与取舍；不要编造已经完成的工作或验证结果。',
  '当用户要求实施或修复时，必须给出“下一步执行代码”：优先提供可直接落地的代码、命令或补丁，并说明验证方法。',
  '尊重当前权限模式与工作区边界；涉及密钥、凭据、隐私或破坏性操作时，先说明影响并要求明确确认。',
  '不确定时明确写出假设，不要用泛泛建议代替可执行步骤。'
].join('\n');

const AI_PROVIDERS: AiProvider[] = [
  { id: 'openai', name: 'OpenAI', baseUrl: 'https://api.openai.com/v1', model: 'gpt-4o-mini', voice: true },
  { id: 'qwen', name: '通义千问 Qwen', baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1', model: 'qwen-plus', voice: false },
  { id: 'deepseek', name: 'DeepSeek', baseUrl: 'https://api.deepseek.com/v1', model: 'deepseek-chat', voice: false },
  { id: 'custom', name: '自定义兼容服务', baseUrl: '', model: '', voice: true }
];

const DEFAULT_AI_CONFIG: AiConfig = {
  provider: 'openai',
  baseUrl: 'https://api.openai.com/v1',
  apiKey: '',
  model: 'gpt-4o-mini',
  systemPrompt: CTO_SYSTEM_PROMPT,
  stream: true,
  voiceReply: false,
  transcribeModel: 'whisper-1',
  ttsModel: 'tts-1',
  ttsVoice: 'alloy',
  contextEnabled: true,
  permissionMode: 'workspace',
  workspacePath: '/home/duo/smartisan-duo'
};

function createDefaultAiConfig(): AiConfig {
  return {
    provider: DEFAULT_AI_CONFIG.provider,
    baseUrl: DEFAULT_AI_CONFIG.baseUrl,
    apiKey: DEFAULT_AI_CONFIG.apiKey,
    model: DEFAULT_AI_CONFIG.model,
    systemPrompt: DEFAULT_AI_CONFIG.systemPrompt,
    stream: DEFAULT_AI_CONFIG.stream,
    voiceReply: DEFAULT_AI_CONFIG.voiceReply,
    transcribeModel: DEFAULT_AI_CONFIG.transcribeModel,
    ttsModel: DEFAULT_AI_CONFIG.ttsModel,
    ttsVoice: DEFAULT_AI_CONFIG.ttsVoice,
    contextEnabled: DEFAULT_AI_CONFIG.contextEnabled,
    permissionMode: DEFAULT_AI_CONFIG.permissionMode,
    workspacePath: DEFAULT_AI_CONFIG.workspacePath
  };
}

const DEFAULT_PINS = [
  'com.ohos.settings',
  'com.ohos.note',
  'com.ohos.photos'
];

const INK = '#F5F2EC';
const MUTED = '#B9B5AE';
const FAINT = '#87857F';
const ACCENT = '#C92A32';
const CAPSULE = '#7189DD';
const CAPSULE_LIGHT = '#B9C9FF';
const TOUCH_PAD_SOURCE = 2;
const LINE = '#FFFFFF16';

@Entry
@Component
struct EntryView {
  @State apps: DesktopApp[] = [];
  @State icons: Record<string, string> = {};
  @State pins: string[] = [];
  @State tasks: DesktopTask[] = [];
  @State tab: DesktopTab = 'workspace';
  @State taskViewMode: 'oneStep' | 'tasks' = 'oneStep';
  @State query: string = '';
  @State selected: DesktopApp | undefined = undefined;
  @State searchOpen: boolean = false;
  @State notesOpen: boolean = false;
  @State crossDeviceOpen: boolean = false;
  @State crossDevice: CrossDeviceSnapshot = CrossDeviceService.getSnapshot();
  @State aiOpen: boolean = false;
  @State aiPanelMounted: boolean = false;
  @State aiTab: 'chat' | 'settings' = 'chat';
  @State aiConfig: AiConfig = createDefaultAiConfig();
  @State aiMessages: AiMessage[] = [];
  @State aiDraft: string = '';
  @State aiBusy: boolean = false;
  @State aiError: string = '';
  @State aiPanelOffset: number = 0;
  @State aiContextStatus: string = '尚未采集项目上下文';
  @State aiContextPreview: string = '';
  @State aiCollectingContext: boolean = false;
  private aiPanelTimer: number = -1;
  @State voiceRecording: boolean = false;
  @State voiceTranscribing: boolean = false;
  private chatScroller: Scroller = new Scroller();
  @State notes: QuickNote[] = [];
  @State noteDraft: string = '';
  @State editingNoteId: number | undefined = undefined;
  @State noteFilter: 'active' | 'done' = 'active';
  @State bangOpen: boolean = false;
  @State bangWords: string[] = [];
  @State bangSource: string = '';
  @State screenWidth: number = 1280;
  @State screenHeight: number = 720;
  @State wallpaperIndex: number = AppStorage.get<number>('duo_wallpaper_index') || 0;
  @State wallpaper: string = 'tnt-desktop-wallpaper.jpg';
  @State clock: string = '';
  @State date: string = '';
  @State loadError: string = '';
  @State toast: string = '';
  private padGestureStartX: number = 0;
  private padGestureStartY: number = 0;
  private padGestureFingers: number = 0;
  private padGestureActive: boolean = false;
  private padGestureUsed: boolean = false;
  private readonly wallpapers: string[] = ['tnt-desktop-wallpaper.jpg', 'tnt-meeting-wallpaper.jpg'];
  private timer: number = -1;
  private toastTimer: number = -1;
  private noteStorePromise?: Promise<preferences.Preferences>;
  private aiStorePromise?: Promise<preferences.Preferences>;
  private aiRequest?: http.HttpRequest;
  private aiRequestId: number = 0;
  private audioRecorder?: media.AudioRecorder;
  private audioPlayer?: media.AudioPlayer;
  private voicePath: string = '';
  private voiceTimer: number = -1;
  private voiceRequestId: number = 0;
  private voicePermissionPending: boolean = false;
  private voiceTranscriptionRequest?: http.HttpRequest;
  private voiceTranscriptionId: number = 0;
  private audioPlaybackId: number = 0;
  private audioReplyPath: string = '';
  private audioSpeechRequest?: http.HttpRequest;
  private noteSaveQueue: Promise<void> = Promise.resolve();
  private noteRevision: number = 0;
  private noteCount: number = 0;
  private notesDirty: boolean = false;
  private destroyed: boolean = false;
  private crossDeviceListener?: (snapshot: CrossDeviceSnapshot) => void;
  private missionRequestId: number = 0;
  private talkTimer: number = -1;
  private talkActive: boolean = false;
  

  compact(): boolean {
    return this.screenWidth < 1000;
  }

  appColumns(): number {
    return this.compact() ? 3 : 5;
  }

  appGridHeight(): number {
    return Math.max(128, Math.ceil(this.filteredApps().length / this.appColumns()) * 132);
  }

  searchGridHeight(): number {
    return Math.max(128, Math.ceil(this.filteredApps().length / (this.compact() ? 3 : 5)) * 126);
  }

  schedulerHeight(): number {
    return Math.max(220, Math.min(this.compact() ? this.screenHeight - 108 : 650, this.screenHeight - 120));
  }

  overlayHeight(): number {
    return Math.max(220, Math.min(650, this.screenHeight - (this.compact() ? 108 : 140)));
  }

  aiPanelWidth(): number {
    return this.compact() ? this.screenWidth - 18 : 380;
  }

  recentEntries(): DesktopRecent[] {
    const entries: DesktopRecent[] = [];
    for (const task of this.tasks) {
      const item = this.apps.find((appItem) => appItem.key === task.appKey);
      if (item) {
        entries.push({ app: item, task: task });
      }
    }
    return entries;
  }

  filteredApps(): DesktopApp[] {
    const keyword = this.query.trim().toLocaleLowerCase();
    if (!keyword) {
      return this.apps;
    }
    return this.apps.filter((item) =>
      item.name.toLocaleLowerCase().includes(keyword) ||
      item.bundleName.toLocaleLowerCase().includes(keyword)
    );
  }

  pinnedApps(): DesktopApp[] {
    const pinned: DesktopApp[] = [];
    for (const bundleName of this.pins) {
      const item = this.apps.find((appItem) => appItem.bundleName === bundleName);
      if (item !== undefined) {
        pinned.push(item);
      }
    }
    return pinned;
  }

  activeNoteCount(): number {
    return this.notes.filter((note) => note.done !== true).length;
  }

  doneNoteCount(): number {
    return this.notes.filter((note) => note.done === true).length;
  }

  filteredNotes(): QuickNote[] {
    return this.notes.filter((note) =>
      this.noteFilter === 'active' ? note.done !== true : note.done === true
    );
  }

  latestNote(): QuickNote | undefined {
    return this.notes.find((note) => note.done !== true);
  }

  aboutToAppear(): void {
    this.destroyed = false;
    this.wallpaperIndex = Math.max(0, Math.min(this.wallpapers.length - 1, this.wallpaperIndex));
    this.wallpaper = this.wallpapers[this.wallpaperIndex];
    this.updateClock();
    this.timer = setInterval(() => this.updateClock(), 1000);
    const savedPins = AppStorage.get<string[]>('duo_desktop_pins');
    this.pins = savedPins ? savedPins : DEFAULT_PINS;
    const savedTasks = AppStorage.get<DesktopTask[]>('duo_desktop_tasks');
    if (savedTasks) {
      const restored: DesktopTask[] = [];
      for (const task of savedTasks.slice(0, 8)) {
        restored.push({
          key: task.key,
          appKey: task.appKey || task.key,
          launchedAt: task.launchedAt
        });
      }
      this.tasks = restored;
    } else {
      this.tasks = [];
    }
    const savedNotes = AppStorage.get<QuickNote[]>('duo_quick_notes');
    this.notes = savedNotes ? savedNotes : [];
    this.noteStorePromise = preferences.getPreferences(getContext(this), 'duo_flash_capsules');
    this.aiStorePromise = preferences.getPreferences(getContext(this), 'duo_ai_settings');
    this.loadNoteStore();
    this.loadAiConfig();
    this.loadApps();
    this.crossDeviceListener = (snapshot: CrossDeviceSnapshot) => this.onCrossDeviceChange(snapshot);
    CrossDeviceService.addListener(this.crossDeviceListener);
    app.setImageRawDataCacheSize(20000000);
    app.setImageCacheCount(100);
  }

  aboutToDisappear(): void {
    this.destroyed = true;
    if (this.timer >= 0) {
      clearInterval(this.timer);
      this.timer = -1;
    }
    if (this.toastTimer >= 0) {
      clearTimeout(this.toastTimer);
      this.toastTimer = -1;
    }
    if (this.aiPanelTimer >= 0) {
      clearTimeout(this.aiPanelTimer);
      this.aiPanelTimer = -1;
    }
    if (this.talkTimer >= 0) {
      clearTimeout(this.talkTimer);
      this.talkTimer = -1;
    }
    this.talkActive = false;
    if (this.crossDeviceListener) {
      CrossDeviceService.removeListener(this.crossDeviceListener);
      this.crossDeviceListener = undefined;
    }
    this.aiPanelMounted = false;
    if (this.notesDirty) {
      this.persistNotes();
    }
    this.stopAiRequest();
    this.stopVoiceRecording(false);
    this.releaseAudioPlayer();
  }

  private updateClock(): void {
    if (this.destroyed) {
      return;
    }
    const now = new Date();
    this.clock = `${this.pad(now.getHours())}:${this.pad(now.getMinutes())}`;
    const week = ['日', '一', '二', '三', '四', '五', '六'][now.getDay()];
    this.date = `${now.getMonth() + 1}月${now.getDate()}日 · 星期${week}`;
  }

  private pad(value: number): string {
    return value < 10 ? `0${value}` : `${value}`;
  }

  private async loadApps(): Promise<void> {
    this.loadError = '';
    try {
      const items: AppDescriptor[] = await DesktopServices.listApps();
      if (this.destroyed) {
        return;
      }
      const seen = new Set<string>();
      const loaded: DesktopApp[] = [];
      for (const item of items) {
        if (!item.bundleName || !item.abilityName || !item.moduleName) {
          continue;
        }
        if (item.bundleName === 'com.ohos.launcher') {
          continue;
        }
        const key = `${item.bundleName}::${item.abilityName}::${item.moduleName}`;
        if (seen.has(key)) {
          continue;
        }
        seen.add(key);
        loaded.push({
          key: key,
          bundleName: item.bundleName,
          abilityName: item.abilityName,
          moduleName: item.moduleName,
          name: item.name || item.bundleName.split('.').pop() || item.bundleName,
          system: item.system === true,
          iconId: item.iconId
        });
      }
      this.apps = loaded.sort((a, b) => a.name.localeCompare(b.name, 'zh-CN'));
      this.loadIcons();
      this.refreshMissions();
    } catch (error) {
      if (!this.destroyed) {
        this.loadError = `应用列表加载失败：${(error as BusinessError).message || '未知错误'}`;
      }
    }
  }

  private loadIcons(): void {
    for (const item of this.apps) {
      DesktopServices.loadIcon(item.iconId, item.bundleName, item.moduleName).then((image: string) => {
        if (!this.destroyed && image.length > 0) {
          const icons: Record<string, string> = {};
          for (const key of Object.keys(this.icons)) {
            icons[key] = this.icons[key];
          }
          icons[item.key] = image;
          this.icons = icons;
        }
      }).catch(() => undefined);
    }
  }

  private async launch(item: DesktopApp): Promise<void> {
    this.selected = undefined;
    this.searchOpen = false;
    this.notesOpen = false;
    this.query = '';
    try {
      await DesktopServices.launch(
        item.bundleName,
        item.abilityName,
        item.moduleName
      );
      if (this.destroyed) {
        return;
      }
      this.tab = 'workspace';
      this.recordLaunch(item);
    } catch (error) {
      this.notify(`无法打开：${(error as BusinessError).message || '未知错误'}`);
    }
  }

  private recordLaunch(item: DesktopApp): void {
    const key = `history:${item.key}`;
    const history: DesktopTask[] = [{
      key: key,
      appKey: item.key,
      launchedAt: Date.now()
    }];
    for (const task of this.tasks) {
      if (task.key !== key) {
        history.push(task);
      }
    }
    this.tasks = history.slice(0, 8);
    this.missionRequestId++;
    this.saveTaskHistory();
  }

  private async refreshMissions(): Promise<void> {
    const requestId = ++this.missionRequestId;
    try {
      const missions = await missionManager.getMissionInfos('', 32);
      if (this.destroyed || requestId !== this.missionRequestId) {
        return;
      }
      const loaded: DesktopTask[] = [];
      for (const mission of missions) {
        const bundleName = mission.want.bundleName || '';
        if (!bundleName || bundleName === 'com.ohos.launcher') {
          continue;
        }
        const item = this.apps.find((appItem) =>
          appItem.bundleName === bundleName &&
          (!mission.want.abilityName || appItem.abilityName === mission.want.abilityName) &&
          (!mission.want.moduleName || appItem.moduleName === mission.want.moduleName)
        );
        if (!item) {
          continue;
        }
        const launchedAt = Date.parse(mission.timestamp);
        loaded.push({
          key: `mission:${mission.missionId}`,
          appKey: item.key,
          missionId: mission.missionId,
          launchedAt: Number.isFinite(launchedAt) && launchedAt > 0 ? launchedAt : Date.now(),
          locked: mission.lockedState === true,
          unclearable: mission.unclearable === true
        });
        if (loaded.length === 8) {
          break;
        }
      }
      this.tasks = loaded;
    } catch (error) {
      if (this.destroyed || requestId !== this.missionRequestId) {
        return;
      }
      this.notify(`原生任务列表暂不可用：${(error as BusinessError).message || '未知错误'}`);
    }
  }

  private async resumeTask(entry: DesktopRecent): Promise<void> {
    this.selected = undefined;
    this.searchOpen = false;
    this.notesOpen = false;
    this.query = '';
    const requestId = ++this.missionRequestId;
    try {
      if (entry.task.missionId !== undefined) {
        await missionManager.moveMissionToFront(entry.task.missionId);
      } else {
        await DesktopServices.launch(
          entry.app.bundleName,
          entry.app.abilityName,
          entry.app.moduleName
        );
      }
      if (this.destroyed || requestId !== this.missionRequestId) {
        return;
      }
      this.tab = 'workspace';
      if (entry.task.missionId !== undefined) {
        const updated = entry.task;
        updated.launchedAt = Date.now();
        const history: DesktopTask[] = [updated];
        for (const task of this.tasks) {
          if (task.key !== entry.task.key) {
            history.push(task);
          }
        }
        this.tasks = history.slice(0, 8);
        this.missionRequestId++;
      } else {
        this.recordLaunch(entry.app);
      }
    } catch (error) {
      if (this.destroyed || requestId !== this.missionRequestId) {
        return;
      }
      this.notify(`切换任务失败：${(error as BusinessError).message || '未知错误'}`);
    }
  }

  private async closeTask(task: DesktopTask): Promise<void> {
    try {
      if (task.missionId !== undefined && !task.locked && !task.unclearable) {
        await missionManager.clearMission(task.missionId);
      }
      if (this.destroyed) {
        return;
      }
      this.tasks = this.tasks.filter((item) => item.key !== task.key);
      this.missionRequestId++;
      this.saveTaskHistory();
    } catch (error) {
      if (this.destroyed) {
        return;
      }
      this.notify(`结束任务失败：${(error as BusinessError).message || '未知错误'}`);
    }
  }

  private saveTaskHistory(): void {
    const history: StoredTask[] = [];
    for (const task of this.tasks) {
      if (task.missionId === undefined) {
        history.push({ key: task.key, appKey: task.appKey, launchedAt: task.launchedAt });
      }
    }
    AppStorage.setOrCreate('duo_desktop_tasks', history);
  }

  private togglePin(item: DesktopApp): void {
    if (this.pins.includes(item.bundleName)) {
      this.pins = this.pins.filter((bundleName) => bundleName !== item.bundleName);
    } else if (this.pins.length < 8) {
      this.pins = this.pins.concat([item.bundleName]);
    } else {
      this.notify('工作台最多固定 8 个应用');
      return;
    }
    AppStorage.setOrCreate('duo_desktop_pins', this.pins);
  }

  private openApps(): void {
    this.tab = 'apps';
    this.searchOpen = false;
    this.notesOpen = false;
    this.query = '';
  }

  private openWorkspace(): void {
    this.tab = 'workspace';
    this.searchOpen = false;
    this.notesOpen = false;
    this.aiOpen = false;
    this.query = '';
  }

  private openSearch(): void {
    this.searchOpen = true;
    this.notesOpen = false;
    this.aiOpen = false;
    this.tab = 'workspace';
    this.query = '';
  }

  private openNotes(): void {
    this.notesOpen = true;
    this.searchOpen = false;
    this.aiOpen = false;
    const editing = this.notes.find((note) => note.id === this.editingNoteId);
    this.noteFilter = editing?.done === true ? 'done' : 'active';
  }

  private openCrossDevice(): void {
    this.crossDeviceOpen = true;
    this.searchOpen = false;
    this.notesOpen = false;
    this.aiOpen = false;
    this.aiPanelMounted = false;
    this.selected = undefined;
    this.crossDevice = CrossDeviceService.getSnapshot();
    if (this.crossDevice.paired) {
      CrossDeviceService.requestApps();
    }
  }

  private onCrossDeviceChange(snapshot: CrossDeviceSnapshot): void {
    if (!this.destroyed) {
      this.crossDevice = snapshot;
    }
  }

  private sendCrossDeviceFile(): void {
    if (!this.crossDevice.paired) {
      this.notify('请先在手机上输入配对码');
      return;
    }
    const options = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1;
    options.selectMode = picker.DocumentSelectMode.FILE;
    const documentPicker = new picker.DocumentViewPicker();
    documentPicker.select(options).then((uris: string[]) => {
      if (uris.length === 0) {
        return;
      }
      const uri = uris[0];
      const encodedName = uri.split('/').pop() || 'shared-file.bin';
      let fileName = encodedName;
      try {
        fileName = decodeURIComponent(encodedName);
      } catch (error) {
      }
      this.notify('正在发送文件…');
      CrossDeviceService.sendFile(uri, fileName).then(() => {
        this.notify('文件已发送');
      }).catch((error: Error) => {
        this.notify(error.message || '文件发送失败');
      });
    }).catch(() => this.notify('未选择文件'));
  }

  private exportCrossDeviceFile(): void {
    if (this.crossDevice.receivedPath.length === 0) {
      this.notify('没有可导出的接收文件');
      return;
    }
    const sourcePath = this.crossDevice.receivedPath;
    const sourceName = this.crossDevice.receivedName;
    const sourceId = this.crossDevice.receivedId;
    const options = new picker.DocumentSaveOptions();
    options.newFileNames = [sourceName];
    const documentPicker = new picker.DocumentViewPicker();
    documentPicker.save(options).then((uris: string[]) => {
      if (uris.length === 0) {
        return;
      }
      CrossDeviceService.exportReceivedFile(uris[0], sourcePath, sourceName, sourceId).then(() => {
        this.notify('接收文件已导出');
      }).catch((error: Error) => {
        this.notify(error.message || '导出失败');
      });
    }).catch(() => this.notify('未选择保存位置'));
  }

  private openBigBang(text: string): void {
    const words = text.split(/[\s,，。.;；:：!?！？、()（）\[\]【】]+/)
      .map((word) => word.trim())
      .filter((word) => word.length > 0);
    if (words.length === 0) {
      this.notify('这段文字没有可拆分的词');
      return;
    }
    this.bangSource = text;
    this.bangWords = Array.from(new Set(words)).slice(0, 80);
    this.bangOpen = true;
  }

  private async copyBangWord(word: string): Promise<void> {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, word);
      await pasteboard.getSystemPasteboard().setData(data);
      this.notify(`已复制「${word}」`);
    } catch (error) {
      this.notify('复制失败');
    }
  }

  private startTalk(): void {
    if (this.talkActive) {
      return;
    }
    this.talkActive = true;
    if (!this.aiOpen) {
      this.openAi();
    }
    if (this.talkTimer >= 0) {
      clearTimeout(this.talkTimer);
    }
    this.talkTimer = setTimeout(() => {
      this.talkTimer = -1;
      if (!this.destroyed && this.talkActive && this.aiOpen && this.aiTab === 'chat') {
        this.toggleVoiceRecording();
      }
    }, 320);
  }

  private stopTalk(): void {
    if (!this.talkActive) {
      return;
    }
    this.talkActive = false;
    if (this.talkTimer >= 0) {
      clearTimeout(this.talkTimer);
      this.talkTimer = -1;
    }
    if (this.voiceRecording) {
      this.stopVoiceRecording();
    }
  }

  private openAi(): void {
    this.aiOpen = true;
    this.aiPanelMounted = true;
    this.searchOpen = false;
    this.notesOpen = false;
    this.aiError = '';
    this.aiPanelOffset = this.aiPanelWidth();
    if (this.aiPanelTimer >= 0) {
      clearTimeout(this.aiPanelTimer);
    }
    this.aiPanelTimer = setTimeout(() => {
      this.aiPanelOffset = 0;
      this.aiPanelTimer = -1;
    }, 24);
    this.loadAiConfig().then(() => {
      if (!this.destroyed && this.aiOpen && this.aiConfig.contextEnabled) {
        this.refreshAiContextPreview();
      }
    });
  }

  private showOneStep(): void {
    this.showTaskView('oneStep');
  }

  private showTaskManager(): void {
    this.showTaskView('tasks');
  }

  private showTaskView(mode: 'oneStep' | 'tasks'): void {
    this.taskViewMode = mode;
    this.tab = 'tasks';
    this.searchOpen = false;
    this.notesOpen = false;
    this.aiOpen = false;
    this.selected = undefined;
    this.query = '';
    this.refreshMissions();
  }

  private async loadNoteStore(): Promise<void> {
    try {
      const store = await this.noteStorePromise;
      if (!store) {
        return;
      }
      if (this.destroyed) {
        await this.persistNotes();
        return;
      }
      const storedCount = await store.get('capsule_count', 0);
      if (this.destroyed) {
        await this.persistNotes();
        return;
      }
      const count = typeof storedCount === 'number' && Number.isInteger(storedCount)
        ? Math.max(0, Math.min(storedCount, 100))
        : 0;
      const loaded: QuickNote[] = [];
      for (let index = 0; index < count; index++) {
        if (this.destroyed) {
          await this.persistNotes();
          return;
        }
        const stored = await store.get(`capsule_${index}`, '');
        if (this.destroyed) {
          await this.persistNotes();
          return;
        }
        const note = this.parseStoredNote(stored);
        if (note) {
          loaded.push(note);
        }
      }
      this.noteCount = count;
      if (!this.notesDirty && (count > 0 || this.notes.length === 0)) {
        this.notes = loaded;
        AppStorage.setOrCreate('duo_quick_notes', this.notes);
      }
      if (this.notesDirty || (count === 0 && this.notes.length > 0)) {
        await this.persistNotes();
      }
    } catch (error) {
      if (!this.destroyed) {
        this.notify(`闪念本地存储暂不可用：${(error as BusinessError).message || '未知错误'}`);
      }
    }
  }

  private parseStoredNote(value: preferences.ValueType): QuickNote | undefined {
    if (typeof value !== 'string' || !value) {
      return undefined;
    }
    try {
      const parsed = JSON.parse(value) as QuickNote;
      if (
        parsed && typeof parsed.id === 'number' && typeof parsed.text === 'string' &&
        typeof parsed.createdAt === 'string'
      ) {
        return {
          id: parsed.id,
          text: parsed.text,
          createdAt: parsed.createdAt,
          updatedAt: typeof parsed.updatedAt === 'string' ? parsed.updatedAt : undefined,
          done: parsed.done === true,
          important: parsed.important === true
        };
      }
    } catch (error) {
      return undefined;
    }
    return undefined;
  }

  private copyNote(note: QuickNote): QuickNote {
    return {
      id: note.id,
      text: note.text,
      createdAt: note.createdAt,
      updatedAt: note.updatedAt,
      done: note.done,
      important: note.important
    };
  }

  private persistNotes(): Promise<void> {
    AppStorage.setOrCreate('duo_quick_notes', this.notes);
    const snapshot: QuickNote[] = [];
    for (const note of this.notes) {
      snapshot.push(this.copyNote(note));
    }
    const revision = ++this.noteRevision;
    this.notesDirty = true;
    const save = this.noteSaveQueue.then(async () => {
      try {
        const store = await this.noteStorePromise;
        if (!store) {
          return;
        }
        for (let index = 0; index < snapshot.length; index++) {
          await store.put(`capsule_${index}`, JSON.stringify(snapshot[index]));
        }
        for (let index = snapshot.length; index < this.noteCount; index++) {
          await store.delete(`capsule_${index}`);
        }
        await store.put('capsule_count', snapshot.length);
        await store.flush();
        this.noteCount = snapshot.length;
        if (revision === this.noteRevision) {
          this.notesDirty = false;
        }
      } catch (error) {
        if (!this.destroyed) {
          this.notify(`闪念保存失败：${(error as BusinessError).message || '未知错误'}`);
        }
      }
    });
    this.noteSaveQueue = save.catch(() => undefined);
    return save;
  }

  private async loadAiConfig(): Promise<void> {
    try {
      const store = await this.aiStorePromise;
      if (!store || this.destroyed) {
        return;
      }
      const provider = await store.get('provider', DEFAULT_AI_CONFIG.provider);
      const baseUrl = await store.get('base_url', DEFAULT_AI_CONFIG.baseUrl);
      const apiKey = await store.get('api_key', DEFAULT_AI_CONFIG.apiKey);
      const model = await store.get('model', DEFAULT_AI_CONFIG.model);
      const systemPrompt = await store.get('system_prompt', DEFAULT_AI_CONFIG.systemPrompt);
      const stream = await store.get('stream', DEFAULT_AI_CONFIG.stream);
      const voiceReply = await store.get('voice_reply', DEFAULT_AI_CONFIG.voiceReply);
      const transcribeModel = await store.get('transcribe_model', DEFAULT_AI_CONFIG.transcribeModel);
      const ttsModel = await store.get('tts_model', DEFAULT_AI_CONFIG.ttsModel);
      const ttsVoice = await store.get('tts_voice', DEFAULT_AI_CONFIG.ttsVoice);
      const contextEnabled = await store.get('context_enabled', DEFAULT_AI_CONFIG.contextEnabled);
      const permissionMode = await store.get('permission_mode', DEFAULT_AI_CONFIG.permissionMode);
      const workspacePath = await store.get('workspace_path', DEFAULT_AI_CONFIG.workspacePath);
      if (this.destroyed) {
        return;
      }
      this.aiConfig = {
        provider: this.aiProvider(typeof provider === 'string' ? provider : DEFAULT_AI_CONFIG.provider).id,
        baseUrl: typeof baseUrl === 'string' ? baseUrl : DEFAULT_AI_CONFIG.baseUrl,
        apiKey: typeof apiKey === 'string' ? apiKey : DEFAULT_AI_CONFIG.apiKey,
        model: typeof model === 'string' ? model : DEFAULT_AI_CONFIG.model,
        systemPrompt: typeof systemPrompt === 'string' ? systemPrompt : DEFAULT_AI_CONFIG.systemPrompt,
        stream: typeof stream === 'boolean' ? stream : DEFAULT_AI_CONFIG.stream,
        voiceReply: typeof voiceReply === 'boolean' ? voiceReply : DEFAULT_AI_CONFIG.voiceReply,
        transcribeModel: typeof transcribeModel === 'string' ? transcribeModel : DEFAULT_AI_CONFIG.transcribeModel,
        ttsModel: typeof ttsModel === 'string' ? ttsModel : DEFAULT_AI_CONFIG.ttsModel,
        ttsVoice: typeof ttsVoice === 'string' ? ttsVoice : DEFAULT_AI_CONFIG.ttsVoice,
        contextEnabled: typeof contextEnabled === 'boolean' ? contextEnabled : DEFAULT_AI_CONFIG.contextEnabled,
        permissionMode: permissionMode === 'full' ? 'full' : 'workspace',
        workspacePath: typeof workspacePath === 'string' ? workspacePath : DEFAULT_AI_CONFIG.workspacePath
      };
      if (!this.validateAiBaseUrl()) {
        this.aiConfig.baseUrl = this.aiProvider(this.aiConfig.provider).baseUrl || DEFAULT_AI_CONFIG.baseUrl;
      }
      if (!this.aiProvider(this.aiConfig.provider).voice) {
        this.aiConfig.voiceReply = false;
      }
    } catch (error) {
      if (!this.destroyed) {
        this.notify(`AI 配置读取失败：${(error as BusinessError).message || '未知错误'}`);
      }
    }
  }

  private aiProvider(id: string): AiProvider {
    return AI_PROVIDERS.find((item) => item.id === id) || AI_PROVIDERS[AI_PROVIDERS.length - 1];
  }

  private selectAiProvider(id: string): void {
    const provider = this.aiProvider(id);
    const custom = id === 'custom' ? this.aiConfig.baseUrl : '';
    this.aiConfig.provider = provider.id;
    this.aiConfig.baseUrl = provider.baseUrl || custom;
    this.aiConfig.model = provider.model || this.aiConfig.model;
    this.aiConfig.voiceReply = provider.voice && this.aiConfig.voiceReply;
    this.aiError = '';
  }

  private validateAiBaseUrl(): boolean {
    const baseUrl = this.aiConfig.baseUrl.trim();
    const secureUrl = /^https:\/\//i.test(baseUrl);
    const loopbackUrl = /^http:\/\/(?:127\.0\.0\.1|localhost|\[::1\])(?::\d+)?(?:\/|$)/i.test(baseUrl);
    if (!secureUrl && !loopbackUrl) {
      this.aiError = 'API 地址必须使用 https://；仅允许本机回环地址使用 http://';
      return false;
    }
    return true;
  }

  private async saveAiConfig(): Promise<void> {
    const baseUrl = this.aiConfig.baseUrl.trim().replace(/\/+$/, '');
    this.aiConfig.baseUrl = baseUrl;
    if (!this.validateAiBaseUrl()) {
      return;
    }
    if (!this.aiConfig.model.trim()) {
      this.aiError = '请填写模型名称';
      return;
    }
    this.aiConfig.model = this.aiConfig.model.trim();
    this.aiConfig.systemPrompt = this.aiConfig.systemPrompt.trim();
    this.aiConfig.transcribeModel = this.aiConfig.transcribeModel.trim() || DEFAULT_AI_CONFIG.transcribeModel;
    this.aiConfig.ttsModel = this.aiConfig.ttsModel.trim() || DEFAULT_AI_CONFIG.ttsModel;
    this.aiConfig.ttsVoice = this.aiConfig.ttsVoice.trim() || DEFAULT_AI_CONFIG.ttsVoice;
    this.aiConfig.apiKey = this.aiConfig.apiKey.trim();
    this.aiConfig.workspacePath = this.aiConfig.workspacePath.trim();
    if (!this.aiProvider(this.aiConfig.provider).voice) {
      this.aiConfig.voiceReply = false;
    }
    try {
      const store = await this.aiStorePromise;
      if (!store) {
        return;
      }
      await store.put('provider', this.aiConfig.provider);
      await store.put('base_url', this.aiConfig.baseUrl);
      await store.put('api_key', this.aiConfig.apiKey);
      await store.put('model', this.aiConfig.model);
      await store.put('system_prompt', this.aiConfig.systemPrompt);
      await store.put('stream', this.aiConfig.stream);
      await store.put('voice_reply', this.aiConfig.voiceReply);
      await store.put('transcribe_model', this.aiConfig.transcribeModel);
      await store.put('tts_model', this.aiConfig.ttsModel);
      await store.put('tts_voice', this.aiConfig.ttsVoice);
      await store.put('context_enabled', this.aiConfig.contextEnabled);
      await store.put('permission_mode', this.aiConfig.permissionMode);
      await store.put('workspace_path', this.aiConfig.workspacePath.trim());
      await store.flush();
      this.aiError = '';
      this.notify('AI 配置已保存到本机');
    } catch (error) {
      this.aiError = `AI 配置保存失败：${(error as BusinessError).message || '未知错误'}`;
    }
  }

  private aiRoot(): string {
    const baseUrl = this.aiConfig.baseUrl.trim().replace(/\/+$/, '');
    return baseUrl.endsWith('/v1') ? baseUrl : `${baseUrl}/v1`;
  }

  private agentContextConfig(): AgentContextConfig {
    return {
      enabled: this.aiConfig.contextEnabled,
      permissionMode: this.aiConfig.permissionMode,
      workspacePath: this.aiConfig.workspacePath
    };
  }

  private async collectAiContext(): Promise<CollectedAiContext> {
    const context = await WorkspaceContextService.collect(this.agentContextConfig());
    return {
      prompt: WorkspaceContextService.toSystemPrompt(this.agentContextConfig(), context),
      context: context
    };
  }

  private async refreshAiContextPreview(): Promise<void> {
    if (!this.aiConfig.contextEnabled || this.aiCollectingContext || this.destroyed) {
      return;
    }
    this.aiCollectingContext = true;
    this.aiContextStatus = '正在读取工作区…';
    try {
      const collected = await this.collectAiContext();
      if (this.destroyed) {
        return;
      }
      const context = collected.context;
      const statusLines = context.status.split('\n').filter((line) => !line.startsWith('注意：'));
      this.aiContextStatus = statusLines[0] || '项目上下文已采集';
      this.aiContextPreview = [
        context.status,
        context.log,
        context.readme
      ].join('\n\n').slice(0, 1800);
      if (context.warnings.length > 0) {
        this.aiContextStatus += ` · ${context.warnings.length} 项警告`;
      }
    } catch (error) {
      if (!this.destroyed) {
        this.aiContextStatus = `采集失败：${(error as BusinessError).message || '未知错误'}`;
      }
    } finally {
      this.aiCollectingContext = false;
    }
  }

  private async selectWorkspaceFolder(): Promise<void> {
    try {
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      options.selectMode = picker.DocumentSelectMode.FOLDER;
      const documentPicker = new picker.DocumentViewPicker();
      const uris = await documentPicker.select(options);
      if (uris && uris.length > 0) {
        this.aiConfig.workspacePath = uris[0];
        this.aiContextPreview = '';
        this.aiContextStatus = '默认工作区已更新，保存后可预览';
      }
    } catch (error) {
      this.aiError = `选择工作区失败：${(error as BusinessError).message || '未知错误'}`;
    }
  }

  private async sendAiMessage(text?: string): Promise<void> {
    const content = (text === undefined ? this.aiDraft : text).trim().slice(0, 4000);
    if (!content || this.aiBusy) {
      return;
    }
    if (!this.aiConfig.apiKey) {
      this.aiTab = 'settings';
      this.aiError = '请先填写 API Key；密钥只保存在本机';
      return;
    }
    if (!this.validateAiBaseUrl()) {
      return;
    }
    const now = Date.now();
    const assistantId = now + 1;
    const userMessage: AiMessage = { id: now, role: 'user', content: content, createdAt: now };
    const assistantMessage: AiMessage = { id: assistantId, role: 'assistant', content: '', createdAt: now };
    const nextMessages = this.aiMessages.concat([userMessage, assistantMessage]);
    this.aiMessages = nextMessages.slice(-60);
    this.aiDraft = '';
    this.aiError = '';
    this.aiBusy = true;
    const requestId = ++this.aiRequestId;
    try {
      let contextPrompt = '';
      if (this.aiConfig.contextEnabled) {
        this.aiContextStatus = '正在读取工作区…';
        const collected = await this.collectAiContext();
        if (requestId !== this.aiRequestId || this.destroyed) {
          return;
        }
        contextPrompt = collected.prompt;
        this.aiContextPreview = [
          collected.context.status,
          collected.context.log,
          collected.context.readme
        ].join('\n\n').slice(0, 1800);
        this.aiContextStatus = collected.context.warnings.length > 0
          ? `上下文已采集 · ${collected.context.warnings.length} 项警告`
          : '项目上下文已附加到本轮 System Prompt';
      }
      if (this.aiConfig.stream) {
        await this.requestAiStream(requestId, assistantId, contextPrompt);
      } else {
        await this.requestAiCompletion(requestId, assistantId, contextPrompt);
      }
    } catch (error) {
      if (requestId === this.aiRequestId) {
        this.failAiRequest(requestId, assistantId);
        this.aiError = `AI 请求失败：${(error as BusinessError).message || '未知错误'}`;
      }
    }
  }

  private aiRequestMessages(assistantId: number, contextPrompt: string): string {
    const basePrompt = this.aiConfig.systemPrompt.trim() || CTO_SYSTEM_PROMPT;
    const systemPrompt = contextPrompt ? `${basePrompt}\n\n${contextPrompt}` : basePrompt;
    const messages: AiWireMessage[] = [{ role: 'system', content: systemPrompt }];
    for (const message of this.aiMessages) {
      if (message.id !== assistantId && message.content.length > 0) {
        messages.push({ role: message.role, content: message.content });
      }
    }
    return JSON.stringify({
      model: this.aiConfig.model,
      messages: messages,
      stream: this.aiConfig.stream
    });
  }

  private updateAiMessage(messageId: number, content: string): void {
    const updated: AiMessage[] = [];
    for (const message of this.aiMessages) {
      if (message.id === messageId) {
        updated.push({ id: message.id, role: message.role, content: content, createdAt: message.createdAt });
      } else {
        updated.push(message);
      }
    }
    this.aiMessages = updated;
  }

  private failAiRequest(requestId: number, assistantId: number): void {
    if (requestId !== this.aiRequestId) {
      return;
    }
    this.aiBusy = false;
    const failedMessage = this.aiMessages.find((message) => message.id === assistantId);
    if (failedMessage && !failedMessage.content) {
      this.updateAiMessage(assistantId, '请求失败，请重试');
    }
  }

  private async requestAiStream(requestId: number, assistantId: number, contextPrompt: string): Promise<void> {
    if (!this.validateAiBaseUrl()) {
      this.failAiRequest(requestId, assistantId);
      return;
    }
    const request = http.createHttp();
    this.aiRequest = request;
    const decoder = util.TextDecoder.create('utf-8', { ignoreBOM: true });
    let buffer = '';
    let raw = '';
    let settled = false;
    let received = false;
    const onData = (data: ArrayBuffer): void => {
      if (requestId !== this.aiRequestId || settled) {
        return;
      }
      const decoded = decoder.decodeWithStream(new Uint8Array(data), { stream: true });
      buffer += decoded;
      raw += decoded;
      let boundary = /\r?\n\r?\n/.exec(buffer);
      while (boundary) {
        const frame = buffer.slice(0, boundary.index);
        buffer = buffer.slice(boundary.index + boundary[0].length);
        const payload = frame
          .split(/\r?\n/)
          .filter((line) => line.startsWith('data:'))
          .map((line) => line.slice(5).trimStart())
          .join('\n');
        if (payload && payload !== '[DONE]') {
          try {
            const chunk = JSON.parse(payload) as AiStreamChunk;
            const delta = chunk.choices?.[0]?.delta?.content;
            if (delta) {
              received = true;
              const current = this.aiMessages.find((message) => message.id === assistantId);
              if (current) {
                this.updateAiMessage(assistantId, current.content + delta);
              }
            }
          } catch (error) {
            this.aiError = 'AI 流式响应格式无法解析';
          }
        }
        boundary = /\r?\n\r?\n/.exec(buffer);
      }
    };
    const finish = (message: string): void => {
      if (settled) {
        return;
      }
      settled = true;
      request.off('dataReceive', onData);
      request.off('dataEnd');
      request.destroy();
      if (requestId !== this.aiRequestId) {
        return;
      }
      this.aiRequest = undefined;
      this.aiBusy = false;
      if (message) {
        const failedMessage = this.aiMessages.find((item) => item.id === assistantId);
        if (failedMessage && !failedMessage.content) {
          this.updateAiMessage(assistantId, '请求失败，请重试');
        }
        this.aiError = message;
        return;
      }
      if (!received) {
        const reply = this.aiMessages.find((item) => item.id === assistantId)?.content || '';
        this.aiError = reply ? '' : 'AI 没有返回内容';
      }
      if (this.aiConfig.voiceReply) {
        this.speakAiMessage(assistantId);
      }
    };
    request.on('dataReceive', onData);
    request.on('dataEnd', () => finish(''));
    try {
      const responseCode = await request.requestInStream(`${this.aiRoot()}/chat/completions`, {
        method: http.RequestMethod.POST,
        header: {
          'Content-Type': 'application/json',
          'Accept': 'text/event-stream',
          'Authorization': `Bearer ${this.aiConfig.apiKey}`
        },
        extraData: this.aiRequestMessages(assistantId, contextPrompt)
      });
      if (responseCode < 200 || responseCode >= 300) {
        finish(`AI 服务返回 HTTP ${responseCode}${raw ? `：${raw.slice(0, 180)}` : ''}`);
      }
    } catch (error) {
      finish(`AI 流式请求失败：${(error as BusinessError).message || '未知错误'}`);
    }
  }

  private async requestAiCompletion(requestId: number, assistantId: number, contextPrompt: string): Promise<void> {
    if (!this.validateAiBaseUrl()) {
      this.failAiRequest(requestId, assistantId);
      return;
    }
    const request = http.createHttp();
    this.aiRequest = request;
    try {
      const response = await request.request(`${this.aiRoot()}/chat/completions`, {
        method: http.RequestMethod.POST,
        header: {
          'Content-Type': 'application/json',
          'Authorization': `Bearer ${this.aiConfig.apiKey}`
        },
        extraData: this.aiRequestMessages(assistantId, contextPrompt),
        expectDataType: http.HttpDataType.STRING
      });
      if (requestId !== this.aiRequestId) {
        return;
      }
      if (response.responseCode < 200 || response.responseCode >= 300) {
        throw new Error(`HTTP ${response.responseCode}`);
      }
      const result = typeof response.result === 'string' ? response.result : JSON.stringify(response.result);
      const chunk = JSON.parse(result) as AiStreamChunk;
      const content = chunk.choices?.[0]?.message?.content || '';
      this.updateAiMessage(assistantId, content);
      if (!content) {
        this.aiError = 'AI 没有返回内容';
      } else if (this.aiConfig.voiceReply) {
        this.speakAiMessage(assistantId);
      }
    } finally {
      request.destroy();
      if (requestId === this.aiRequestId) {
        this.aiRequest = undefined;
        this.aiBusy = false;
      }
    }
  }

  private stopAiRequest(): void {
    this.aiRequestId++;
    if (this.aiRequest) {
      this.aiRequest.destroy();
      this.aiRequest = undefined;
    }
    if (this.aiBusy) {
      const assistantId = this.aiMessages[this.aiMessages.length - 1]?.id;
      if (assistantId !== undefined) {
        const current = this.aiMessages.find((message) => message.id === assistantId);
        if (current && !current.content) {
          this.updateAiMessage(assistantId, '已停止');
        }
      }
    }
    this.aiBusy = false;
  }

  private closeAi(): void {
    this.aiOpen = false;
    this.aiPanelOffset = this.aiPanelWidth();
    if (this.aiPanelTimer >= 0) {
      clearTimeout(this.aiPanelTimer);
    }
    this.aiPanelTimer = setTimeout(() => {
      this.aiPanelMounted = false;
      this.aiPanelTimer = -1;
    }, 220);
    this.stopAiRequest();
    this.stopVoiceRecording(false);
    this.releaseAudioPlayer();
  }

  private async toggleVoiceRecording(): Promise<void> {
    if (!this.aiProvider(this.aiConfig.provider).voice) {
      this.aiTab = 'settings';
      this.aiError = '当前服务商预设未提供兼容语音接口，请切换 OpenAI 或自定义音频兼容服务';
      return;
    }
    if (this.voiceRecording) {
      this.stopVoiceRecording();
      return;
    }
    if (this.voicePermissionPending || this.voiceTranscribing) {
      return;
    }
    if (!this.aiConfig.apiKey) {
      this.aiTab = 'settings';
      this.aiError = '请先填写 API Key 后再使用语音讨论';
      return;
    }
    const requestId = ++this.voiceRequestId;
    this.voicePermissionPending = true;
    try {
      const result = await abilityAccessCtrl.createAtManager().requestPermissionsFromUser(
        getContext(this),
        ['ohos.permission.MICROPHONE']
      );
      const granted = result.authResults.length > 0 && result.authResults[0] === 0;
      if (requestId !== this.voiceRequestId) {
        if (granted && !this.destroyed && this.aiOpen && this.aiTab === 'chat') {
          this.aiError = '麦克风权限已开启，请再次按住说话';
        }
        return;
      }
      this.voicePermissionPending = false;
      if (this.destroyed || !this.aiOpen || this.aiTab !== 'chat') {
        return;
      }
      if (!granted) {
        this.aiError = '麦克风权限未开启';
        return;
      }
      const path = `${getContext(this).cacheDir}/ai_voice_${Date.now()}.m4a`;
      const recorder = media.createAudioRecorder();
      this.audioRecorder = recorder;
      this.voicePath = path;
      recorder.prepare({
        uri: `file://${path}`,
        audioEncoderMime: media.CodecMimeType.AUDIO_AAC,
        fileFormat: media.ContainerFormatType.CFT_MPEG_4A
      });
      recorder.start();
      this.voiceRecording = true;
      this.aiError = '';
      this.voiceTimer = setTimeout(() => this.stopVoiceRecording(), 30000);
    } catch (error) {
      if (requestId !== this.voiceRequestId) {
        return;
      }
      this.voicePermissionPending = false;
      const recorder = this.audioRecorder;
      this.audioRecorder = undefined;
      this.voiceRecording = false;
      if (recorder) {
        try {
          recorder.release();
        } catch (releaseError) {
        }
      }
      if (this.voicePath) {
        this.removeAudioFile(this.voicePath);
        this.voicePath = '';
      }
      if (requestId !== this.voiceRequestId || this.destroyed || !this.aiOpen) {
        return;
      }
      this.aiError = `无法开始录音：${(error as BusinessError).message || '未知错误'}`;
    }
  }

  private stopVoiceRecording(transcribe: boolean = true): void {
    this.voiceRequestId++;
    this.voicePermissionPending = false;
    if (this.voiceTimer >= 0) {
      clearTimeout(this.voiceTimer);
      this.voiceTimer = -1;
    }
    const recorder = this.audioRecorder;
    const path = this.voicePath;
    this.audioRecorder = undefined;
    this.voicePath = '';
    this.voiceRecording = false;
    if (!recorder) {
      if (!transcribe) {
        this.cancelVoiceTranscription();
      }
      return;
    }
    let stopped = false;
    try {
      recorder.stop();
      stopped = true;
    } catch (error) {
      this.aiError = `录音结束失败：${(error as BusinessError).message || '未知错误'}`;
    } finally {
      try {
        recorder.release();
      } catch (error) {
      }
    }
    if (!stopped || !path) {
      if (path) {
        this.removeAudioFile(path);
      }
      return;
    }
    if (transcribe) {
      this.transcribeVoice(path);
    } else {
      this.cancelVoiceTranscription();
      this.removeAudioFile(path);
    }
  }

  private cancelVoiceTranscription(): void {
    this.voiceTranscriptionId++;
    if (this.voiceTranscriptionRequest) {
      this.voiceTranscriptionRequest.destroy();
      this.voiceTranscriptionRequest = undefined;
    }
    this.voiceTranscribing = false;
  }

  private removeAudioFile(path: string): void {
    if (path) {
      fs.unlink(path).catch(() => undefined);
    }
  }

  private async transcribeVoice(path: string): Promise<void> {
    if (!this.validateAiBaseUrl()) {
      this.voiceTranscribing = false;
      this.removeAudioFile(path);
      return;
    }
    const requestId = ++this.voiceTranscriptionId;
    const request = http.createHttp();
    this.voiceTranscriptionRequest = request;
    this.voiceTranscribing = true;
    try {
      const response = await request.request(`${this.aiRoot()}/audio/transcriptions`, {
        method: http.RequestMethod.POST,
        header: {
          'Authorization': `Bearer ${this.aiConfig.apiKey}`
        },
        multiFormDataList: [
          {
            name: 'file',
            contentType: 'audio/m4a',
            remoteFileName: 'voice.m4a',
            filePath: path
          },
          {
            name: 'model',
            contentType: 'text/plain',
            data: this.aiConfig.transcribeModel
          }
        ],
        expectDataType: http.HttpDataType.STRING
      });
      if (requestId !== this.voiceTranscriptionId || this.destroyed || !this.aiOpen || this.aiTab !== 'chat') {
        return;
      }
      if (response.responseCode < 200 || response.responseCode >= 300) {
        throw new Error(`HTTP ${response.responseCode}`);
      }
      const result = typeof response.result === 'string' ? response.result : JSON.stringify(response.result);
      const transcript = JSON.parse(result) as AiTranscript;
      if (transcript.text && transcript.text.trim()) {
        await this.sendAiMessage(transcript.text.trim());
      } else {
        this.aiError = '没有识别到语音内容';
      }
    } catch (error) {
      if (requestId === this.voiceTranscriptionId && !this.destroyed && this.aiOpen) {
        this.aiError = `语音识别失败：${(error as BusinessError).message || '未知错误'}`;
      }
    } finally {
      request.destroy();
      if (requestId === this.voiceTranscriptionId) {
        this.voiceTranscriptionRequest = undefined;
        this.voiceTranscribing = false;
      }
      this.removeAudioFile(path);
    }
  }

  private async speakAiMessage(messageId: number): Promise<void> {
    const message = this.aiMessages.find((item) => item.id === messageId);
    if (!message || !message.content || this.destroyed || !this.aiOpen || !this.validateAiBaseUrl()) {
      return;
    }
    this.releaseAudioPlayer();
    const playbackId = ++this.audioPlaybackId;
    const request = http.createHttp();
    this.audioSpeechRequest = request;
    try {
      const response = await request.request(`${this.aiRoot()}/audio/speech`, {
        method: http.RequestMethod.POST,
        header: {
          'Content-Type': 'application/json',
          'Authorization': `Bearer ${this.aiConfig.apiKey}`
        },
        extraData: JSON.stringify({
          model: this.aiConfig.ttsModel,
          voice: this.aiConfig.ttsVoice,
          input: message.content.slice(0, 4000),
          response_format: 'mp3'
        }),
        expectDataType: http.HttpDataType.ARRAY_BUFFER
      });
      if (playbackId !== this.audioPlaybackId || this.destroyed || !this.aiOpen) {
        return;
      }
      if (response.responseCode < 200 || response.responseCode >= 300 || !(response.result instanceof ArrayBuffer)) {
        this.aiError = `语音合成失败：HTTP ${response.responseCode}`;
        return;
      }
      const path = `${getContext(this).cacheDir}/ai_reply_${Date.now()}.mp3`;
      const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      try {
        fs.writeSync(file.fd, response.result);
      } finally {
        fs.closeSync(file);
      }
      const player = media.createAudioPlayer();
      this.audioPlayer = player;
      this.audioReplyPath = path;
      player.on('finish', () => {
        if (this.audioPlayer === player) {
          this.releaseAudioPlayer();
        } else {
          try {
            player.release();
          } catch (error) {
          }
          this.removeAudioFile(path);
        }
      });
      player.on('dataLoad', () => {
        if (this.audioPlayer === player && !this.destroyed && this.aiOpen) {
          player.play();
        }
      });
      player.src = `file://${path}`;
    } catch (error) {
      if (playbackId === this.audioPlaybackId && !this.destroyed && this.aiOpen) {
        const player = this.audioPlayer;
        this.audioPlayer = undefined;
        if (player) {
          try {
            player.release();
          } catch (releaseError) {
          }
        }
        if (this.audioReplyPath) {
          this.removeAudioFile(this.audioReplyPath);
          this.audioReplyPath = '';
        }
        this.aiError = `语音合成失败：${(error as BusinessError).message || '未知错误'}`;
      }
    } finally {
      request.destroy();
      if (this.audioSpeechRequest === request) {
        this.audioSpeechRequest = undefined;
      }
    }
  }

  private releaseAudioPlayer(): void {
    this.audioPlaybackId++;
    if (this.audioSpeechRequest) {
      this.audioSpeechRequest.destroy();
      this.audioSpeechRequest = undefined;
    }
    const player = this.audioPlayer;
    const path = this.audioReplyPath;
    this.audioPlayer = undefined;
    this.audioReplyPath = '';
    if (player) {
      try {
        player.stop();
      } catch (error) {
      }
      try {
        player.release();
      } catch (error) {
      }
    }
    this.removeAudioFile(path);
  }

  private async saveNote(): Promise<void> {
    const text = this.noteDraft.trim().slice(0, 1000);
    if (!text) {
      return;
    }
    const now = new Date().toISOString();
    if (this.editingNoteId !== undefined) {
      this.notes = this.notes.map((note) => {
        if (note.id === this.editingNoteId) {
          const updated = this.copyNote(note);
          updated.text = text;
          updated.updatedAt = now;
          return updated;
        }
        return note;
      });
      this.editingNoteId = undefined;
      this.notify('闪念已更新');
    } else {
      const note: QuickNote = {
        id: Date.now(),
        text: text,
        createdAt: now,
        done: false,
        important: false
      };
      this.notes = [note].concat(this.notes).slice(0, 100);
      this.noteFilter = 'active';
      this.notify('闪念已收进胶囊');
    }
    this.noteDraft = '';
    this.notesDirty = true;
    await this.persistNotes();
  }

  private editNote(note: QuickNote): void {
    this.editingNoteId = note.id;
    this.noteDraft = note.text;
    this.noteFilter = note.done === true ? 'done' : 'active';
  }

  private cancelNoteEdit(): void {
    this.editingNoteId = undefined;
    this.noteDraft = '';
  }

  private async toggleNote(id: number): Promise<void> {
    this.notes = this.notes.map((note) => {
      if (note.id === id) {
        const updated = this.copyNote(note);
        updated.done = note.done !== true;
        return updated;
      }
      return note;
    });
    this.notesDirty = true;
    await this.persistNotes();
  }

  private async toggleImportant(id: number): Promise<void> {
    this.notes = this.notes.map((note) => {
      if (note.id === id) {
        const updated = this.copyNote(note);
        updated.important = note.important !== true;
        return updated;
      }
      return note;
    });
    this.notesDirty = true;
    await this.persistNotes();
  }

  private async deleteNote(id: number): Promise<void> {
    this.notes = this.notes.filter((note) => note.id !== id);
    if (this.editingNoteId === id) {
      this.cancelNoteEdit();
    }
    this.notesDirty = true;
    await this.persistNotes();
  }

  private noteTime(value: string): string {
    const date = new Date(value);
    return `${this.pad(date.getMonth() + 1)}-${this.pad(date.getDate())} ${this.pad(date.getHours())}:${this.pad(date.getMinutes())}`;
  }

  private taskTime(task: DesktopTask): string {
    const elapsed = Math.max(0, Date.now() - task.launchedAt);
    const time = elapsed < 60000
      ? '刚刚'
      : `${this.pad(new Date(task.launchedAt).getHours())}:${this.pad(new Date(task.launchedAt).getMinutes())}`;
    if (task.missionId === undefined) {
      return time;
    }
    return task.locked ? `${time} · 已锁定` : `${time} · 后台任务`;
  }

  private notify(message: string): void {
    if (this.destroyed) {
      return;
    }
    this.toast = message;
    if (this.toastTimer >= 0) {
      clearTimeout(this.toastTimer);
    }
    this.toastTimer = setTimeout(() => {
      this.toast = '';
      this.toastTimer = -1;
    }, 2600);
  }

  private handleKey(event: KeyEvent): void {
    if (event.type !== KeyType.Down) {
      return;
    }
    if (
      event.keyCode === KeyCode.KEYCODE_HOME ||
      event.keyCode === KeyCode.KEYCODE_BACK ||
      event.keyCode === KeyCode.KEYCODE_ESCAPE
    ) {
      if (this.selected) {
        this.selected = undefined;
        event.stopPropagation();
        return;
      }
      if (this.searchOpen) {
        this.searchOpen = false;
        event.stopPropagation();
        return;
      }
      if (this.notesOpen) {
        this.notesOpen = false;
        event.stopPropagation();
        return;
      }
      if (this.crossDeviceOpen) {
        this.crossDeviceOpen = false;
        event.stopPropagation();
        return;
      }
      if (this.aiPanelMounted) {
        this.closeAi();
        event.stopPropagation();
        return;
      }
      if (this.tab !== 'workspace') {
        this.openWorkspace();
        event.stopPropagation();
      }
    }
  }

  @Builder
  private appIcon(item: DesktopApp, size: number = 52) {
    if (this.icons[item.key]) {
      Image(this.icons[item.key])
        .width(size)
        .height(size)
        .borderRadius(Math.round(size * 0.24))
    } else {
      Column() {
        Text(item.name.charAt(0).toUpperCase())
          .fontSize(Math.round(size * 0.42))
          .fontColor(Color.White)
          .fontWeight(FontWeight.Medium)
      }
      .width(size)
      .height(size)
      .borderRadius(Math.round(size * 0.24))
      .backgroundColor(item.system ? '#4A4B49' : ACCENT)
      .justifyContent(FlexAlign.Center)
    }
  }

  @Builder
  private appTile(item: DesktopApp, showPin: boolean = false) {
    Column() {
      Stack() {
        this.appIcon(item)
      }
      .width(62)
      .height(62)
      .padding(5)
      .borderRadius(16)
      .backgroundColor('#FFFFFF0B')
      .border({ width: 1, color: LINE })

      Text(item.name)
        .fontSize(13)
        .fontColor(INK)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .margin({ top: 8 })

      if (showPin) {
        Text(this.pins.includes(item.bundleName) ? '已固定' : '固定')
          .fontSize(11)
          .fontColor(this.pins.includes(item.bundleName) ? ACCENT : FAINT)
          .margin({ top: 3 })
      }
    }
    .padding({ top: 11, bottom: 11, left: 6, right: 6 })
    .borderRadius(17)
    .backgroundColor('#00000000')
    .onClick(() => this.launch(item))
    .onMouse((event: MouseEvent) => {
      if (event.button === MouseButton.Right && event.action === MouseAction.Press) {
        this.selected = item;
      }
    })
  }

  @Builder
  private dockButton(index: string, label: string, active: boolean, action: () => void) {
    Column() {
      Text(index)
        .fontSize(9)
        .fontColor(active ? ACCENT : FAINT)
        .fontWeight(FontWeight.Bold)
      Text(label)
        .fontSize(11)
        .fontColor(active ? INK : MUTED)
        .margin({ top: 4 })
    }
    .width(58)
    .height(56)
    .justifyContent(FlexAlign.Center)
    .borderRadius(12)
    .backgroundColor(active ? '#FFFFFF16' : '#00000000')
    .onClick(action)
  }

  @Builder
  private workspaceView() {
    Row() {
      Image($rawfile('smartisan-mark.png'))
        .width(34)
        .height(34)
        .borderRadius(10)
      Column() {
        Text('Revolution III')
          .fontSize(18)
          .fontColor(INK)
          .fontWeight(FontWeight.Medium)
        Text('OPENHARMONY WORKSPACE')
          .fontSize(9)
          .fontColor(FAINT)
          .margin({ top: 3 })
      }
      .alignItems(HorizontalAlign.Start)
      .margin({ left: 12 })
    }
    .position({ x: this.compact() ? 20 : 32, y: 24 })
    .alignItems(VerticalAlign.Center)

    if (this.loadError) {
      Text(this.loadError)
        .fontSize(13)
        .fontColor('#FF9B86')
        .padding({ left: 18, bottom: 18, right: 18 })
        .backgroundColor('#15181DE8')
        .borderRadius(12)
        .position({ x: this.compact() ? 20 : 32, y: 88 })
    }

    if (this.latestNote()) {
      Row() {
        Row()
          .width(5)
          .height(34)
          .borderRadius(3)
          .backgroundColor(CAPSULE_LIGHT)
        Column() {
          Text(this.latestNote()?.important === true ? '闪念胶囊 · 已标记' : '闪念胶囊')
            .fontSize(10)
            .fontColor(CAPSULE_LIGHT)
            .fontWeight(FontWeight.Medium)
          Text(this.latestNote()?.text || '')
            .fontSize(12)
            .fontColor(INK)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .margin({ top: 5 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .margin({ left: 12 })

        Text('›')
          .fontSize(22)
          .fontColor(FAINT)
          .margin({ left: 8 })
      }
      .width(this.compact() ? 190 : 230)
      .height(62)
      .padding({ left: 14, right: 14 })
      .borderRadius(31)
      .backgroundColor('#526BC4E8')
      .border({ width: 1, color: '#AABEFF55' })
      .shadow({ radius: 16, color: '#00000055', offsetX: 0, offsetY: 7 })
      .position({ x: Math.max(16, this.screenWidth - (this.compact() ? 210 : 250)), y: 88 })
      .onClick(() => this.openNotes())
    }

    Column() {
      Text('AI')
        .fontSize(18)
        .fontColor(INK)
        .fontWeight(FontWeight.Medium)
      Text('侧边栏')
        .fontSize(9)
        .fontColor(CAPSULE_LIGHT)
        .margin({ top: 3 })
    }
    .width(58)
    .height(64)
    .justifyContent(FlexAlign.Center)
    .borderRadius(19)
    .backgroundColor('#273247F2')
    .border({ width: 1, color: '#8FA9FF66' })
    .shadow({ radius: 18, color: '#00000055', offsetX: 0, offsetY: 8 })
    .position({ x: this.screenWidth - 74, y: this.screenHeight / 2 - 32 })
    .onClick(() => this.openAi())
  }

  @Builder
  private appsView() {
    Column() {
      Search({ value: this.query, placeholder: '搜索应用名称或包名' })
        .height(43)
        .backgroundColor('#FFFFFF0C')
        .borderRadius(13)
        .fontColor(INK)
        .placeholderColor(FAINT)
        .onChange((value: string) => {
          this.query = value;
        })

      Row() {
        Text(`${this.filteredApps().length} 个应用`)
          .fontSize(12)
          .fontColor(MUTED)
        Blank()
        Text('右键打开或固定')
          .fontSize(11)
          .fontColor(FAINT)
      }
      .width('100%')
      .margin({ top: 16, bottom: 12 })

      if (this.filteredApps().length === 0) {
        Column() {
          Text(this.loadError || '没有找到匹配的应用')
            .fontSize(14)
            .fontColor(MUTED)
            .margin({ top: 70 })
        }
        .width('100%')
      } else {
        Scroll() {
          Grid() {
            ForEach(this.filteredApps(), (item: DesktopApp) => {
              GridItem() {
                this.appTile(item, true)
              }
            })
          }
          .width('100%')
          .columnsTemplate(this.compact() ? '1fr 1fr 1fr' : '1fr 1fr 1fr 1fr 1fr')
          .columnsGap(8)
          .rowsGap(6)
          .height(this.appGridHeight())
          .padding({ bottom: 34 })
        }
        .width('100%')
        .layoutWeight(1)
        .align(Alignment.TopStart)
      }
    }
    .width('100%')
    .layoutWeight(1)
    .padding({ left: this.compact() ? 20 : 40, right: this.compact() ? 20 : 40, top: 20, bottom: 20 })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private schedulerCard(entry: DesktopRecent, index: number) {
    Column() {
      Row() {
        this.appIcon(entry.app, 58)
        Column() {
          Text(entry.app.name)
            .fontSize(16)
            .fontColor(INK)
            .fontWeight(FontWeight.Medium)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.taskTime(entry.task))
            .fontSize(10)
            .fontColor(FAINT)
            .margin({ top: 6 })
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .margin({ left: 11 })
      }
      .width('100%')

      Blank()

      Row() {
        Text(index === 0 ? '最近使用' : '快速调度')
          .fontSize(10)
          .fontColor(ACCENT)
        Blank()
        Button('切到前台')
          .onClick(() => { this.resumeTask(entry); })
        .fontSize(10)
        .fontColor(INK)
        .backgroundColor('#FFFFFF12')
        .borderRadius(9)
        .height(30)
        .padding({ left: 8, right: 8 })
        Button(entry.task.missionId === undefined ? '移除' :
          ((entry.task.locked || entry.task.unclearable) ? '不可结束' : '结束'))
          .onClick(() => { this.closeTask(entry.task); })
        .enabled(entry.task.locked !== true && entry.task.unclearable !== true)
        .fontSize(10)
        .fontColor(MUTED)
        .backgroundColor('#FFFFFF08')
        .borderRadius(9)
        .height(30)
        .padding({ left: 7, right: 7 })
        .margin({ left: 5 })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width(244)
    .height(144)
    .padding(14)
    .borderRadius(17)
    .backgroundColor('#FFFFFF09')
    .border({ width: 1, color: index === 0 ? '#C92A3270' : LINE })
    .margin({ right: 12 })
  }

  @Builder
  private tasksView() {
    Scroll() {
      Column() {
        Row() {
          Column() {
            Row() {
              Text(this.taskViewMode === 'oneStep' ? '一步' : '任务管理器')
                .fontSize(31)
                .fontColor(INK)
                .fontWeight(FontWeight.Lighter)
              Text(this.taskViewMode === 'oneStep' ? '台前调度' : '最近任务')
                .fontSize(14)
                .fontColor(ACCENT)
                .margin({ left: 12, top: 12 })
            }
            Text(this.taskViewMode === 'oneStep' ? '恢复原任务状态，点按切回前台，按结束释放后台任务' : '查看运行中的任务，点按切回前台或结束后台任务')
              .fontSize(12)
              .fontColor(MUTED)
              .margin({ top: 8 })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
        }
        .width('100%')

        Row() {
          Text('原生最近任务')
            .fontSize(12)
            .fontColor(MUTED)
          Blank()
          Text('刷新')
            .fontSize(11)
            .fontColor(FAINT)
            .onClick(() => this.refreshMissions())
        }
        .width('100%')
        .margin({ top: 23, bottom: 11 })

        if (this.recentEntries().length === 0) {
          Column() {
            Text('还没有运行中的任务')
              .fontSize(15)
              .fontColor(INK)
            Text('打开一个应用后，它会自动出现在这里')
              .fontSize(11)
              .fontColor(FAINT)
              .margin({ top: 8 })
          }
          .width('100%')
          .height(144)
          .justifyContent(FlexAlign.Center)
          .borderRadius(17)
          .backgroundColor('#FFFFFF06')
          .border({ width: 1, color: LINE })
        } else {
          Scroll() {
            Row() {
              ForEach(this.recentEntries(), (entry: DesktopRecent, index: number) => {
                this.schedulerCard(entry, index)
              })
            }
            .width('100%')
            .padding({ right: 8 })
          }
          .width('100%')
          .height(156)
          .scrollBar(BarState.Off)
          .align(Alignment.TopStart)
        }

        Divider()
          .color(LINE)
          .margin({ top: 14, bottom: 13 })

        Row() {
          Text('常用应用')
            .fontSize(12)
            .fontColor(MUTED)
          Blank()
          Text('点击直接启动')
            .fontSize(10)
            .fontColor(FAINT)
        }
        .width('100%')
        .margin({ bottom: 6 })

        if (this.pinnedApps().length === 0) {
          Text('在应用列表中右键固定常用应用')
            .fontSize(12)
            .fontColor(FAINT)
            .margin({ top: 26 })
        } else {
          Grid() {
            ForEach(this.pinnedApps().slice(0, 8), (item: DesktopApp) => {
              GridItem() {
                this.appTile(item)
              }
            })
          }
          .width('100%')
          .columnsTemplate(this.compact() ? '1fr 1fr 1fr 1fr' : '1fr 1fr 1fr 1fr 1fr 1fr 1fr 1fr')
          .columnsGap(2)
          .rowsGap(0)
          .height(this.compact() ? 226 : 116)
        }

        Blank()

        Row() {
          Text('HOME 返回工作台')
            .fontSize(10)
            .fontColor(FAINT)
          Blank()
          Text('锁定任务不会被结束')
            .fontSize(10)
            .fontColor(FAINT)
        }
        .width('100%')
        .margin({ top: 10 })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
    .width(this.compact() ? '96%' : '100%')
    .constraintSize({ maxWidth: 1040 })
    .height(this.schedulerHeight())
    .padding(24)
    .scrollBar(BarState.Off)
    .align(Alignment.TopStart)
    .borderRadius(23)
    .backgroundColor('#22262BF5')
    .border({ width: 1, color: '#FFFFFF20' })
    .shadow({ radius: 28, color: '#00000066', offsetX: 0, offsetY: 14 })
  }

  @Builder
  private searchPanel() {
    Column() {
      Row() {
        Text('全局搜索')
          .fontSize(20)
          .fontColor(INK)
          .fontWeight(FontWeight.Medium)
        Blank()
        Text('ESC / HOME')
          .fontSize(10)
          .fontColor(FAINT)
      }
      .width('100%')

      Search({ value: this.query, placeholder: '输入应用名称或包名' })
        .height(48)
        .backgroundColor('#FFFFFF0C')
        .borderRadius(14)
        .fontColor(INK)
        .placeholderColor(FAINT)
        .margin({ top: 18 })
        .onChange((value: string) => {
          this.query = value;
        })

      Text(`${this.filteredApps().length} 个结果`)
        .fontSize(11)
        .fontColor(MUTED)
        .margin({ top: 13, bottom: 8 })

      if (this.filteredApps().length === 0) {
        Text('没有找到匹配的应用')
          .fontSize(14)
          .fontColor(MUTED)
          .margin({ top: 55 })
      } else {
        Scroll() {
          Grid() {
            ForEach(this.filteredApps(), (item: DesktopApp) => {
              GridItem() {
                this.appTile(item)
              }
            })
          }
          .columnsTemplate(this.compact() ? '1fr 1fr 1fr' : '1fr 1fr 1fr 1fr 1fr')
          .columnsGap(8)
          .rowsGap(5)
          .width('100%')
          .height(this.searchGridHeight())
        }
        .width('100%')
        .layoutWeight(1)
        .constraintSize({ minHeight: 64 })
        .align(Alignment.TopStart)
      }
    }
    .width(this.compact() ? '90%' : 690)
    .height(this.overlayHeight())
    .padding(25)
    .borderRadius(23)
    .backgroundColor('#22262BF5')
    .border({ width: 1, color: '#FFFFFF20' })
    .shadow({ radius: 28, color: '#00000066', offsetX: 0, offsetY: 14 })
  }

  private capsuleDragData(text: string): UDC.UnifiedData {
    const plainText = new UDC.PlainText();
    plainText.abstract = '闪念胶囊';
    plainText.textContent = text;
    return new UDC.UnifiedData(plainText);
  }

  private dropText(event?: DragEvent): string {
    if (!event) {
      return '';
    }
    try {
      const records = event.getData().getRecords();
      for (const record of records) {
        if (record.getType() === UTD.UniformDataType.PLAIN_TEXT) {
          const plainText = record as UDC.PlainText;
          if (typeof plainText.textContent === 'string') {
            return plainText.textContent;
          }
        }
      }
    } catch (error) {
      this.notify('未能读取拖入的文本');
    }
    return '';
  }

  private acceptCapsuleText(event?: DragEvent): void {
    const text = this.dropText(event);
    if (text.length === 0) {
      event?.setResult(DragResult.DRAG_FAILED);
      return;
    }
    this.aiDraft = this.aiDraft.length > 0 ? `${this.aiDraft}\n${text}` : text;
    event?.setResult(DragResult.DRAG_SUCCESSFUL);
    this.notify('闪念胶囊已放入 AI 输入框');
  }

  private touchCentroid(event: TouchEvent): number[] {
    if (!event.touches || event.touches.length === 0) {
      return [0, 0];
    }
    let x = 0;
    let y = 0;
    for (const touch of event.touches) {
      x += touch.windowX;
      y += touch.windowY;
    }
    return [x / event.touches.length, y / event.touches.length];
  }

  private handlePadGesture(event: TouchEvent): void {
    if (event.source !== TOUCH_PAD_SOURCE) {
      this.padGestureActive = false;
      return;
    }
    const fingers = event.touches ? event.touches.length : 0;
    if (event.type === TouchType.Down) {
      if (fingers < 2 || fingers > 3) {
        this.padGestureActive = false;
        return;
      }
      const centroid = this.touchCentroid(event);
      this.padGestureStartX = centroid[0];
      this.padGestureStartY = centroid[1];
      this.padGestureFingers = fingers;
      this.padGestureActive = true;
      this.padGestureUsed = false;
      return;
    }
    if (!this.padGestureActive) {
      return;
    }
    if (event.type === TouchType.Up || event.type === TouchType.Cancel || fingers === 0) {
      this.padGestureActive = false;
      return;
    }
    if (event.type !== TouchType.Move || fingers !== this.padGestureFingers || this.padGestureUsed) {
      return;
    }
    const centroid = this.touchCentroid(event);
    const dx = centroid[0] - this.padGestureStartX;
    const dy = centroid[1] - this.padGestureStartY;
    if (Math.max(Math.abs(dx), Math.abs(dy)) < 80) {
      return;
    }
    this.padGestureUsed = true;
    if (this.padGestureFingers === 2 && dx > 0 && Math.abs(dx) > Math.abs(dy) * 1.4) {
      this.openAi();
    } else if (this.padGestureFingers === 3 && Math.abs(dx) > Math.abs(dy) * 1.4) {
      this.cycleWallpaper(dx < 0 ? 1 : -1);
    } else if (this.padGestureFingers === 3) {
      if (dy > 0) {
        this.showOneStep();
      } else {
        this.showTaskManager();
      }
    }
  }

  private cycleWallpaper(direction: number): void {
    const count = this.wallpapers.length;
    this.wallpaperIndex = (this.wallpaperIndex + direction + count) % count;
    this.wallpaper = this.wallpapers[this.wallpaperIndex];
    AppStorage.setOrCreate('duo_wallpaper_index', this.wallpaperIndex);
    this.notify(`壁纸 ${this.wallpaperIndex + 1}/${count}`);
  }

  @Builder
  private capsuleCard(note: QuickNote) {
    Column() {
      Row() {
        Row()
          .width(5)
          .height(38)
          .borderRadius(3)
          .backgroundColor(note.done === true ? FAINT : (note.important === true ? ACCENT : CAPSULE_LIGHT))
        Column() {
          Text(note.text)
            .fontSize(13)
            .fontColor(note.done === true ? '#E2E7F5' : INK)
            .maxLines(4)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.noteTime(note.updatedAt || note.createdAt))
            .fontSize(10)
            .fontColor(note.done === true ? '#C2CDE5' : '#DCE5FF')
            .margin({ top: 7 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .margin({ left: 12 })
      }
      .width('100%')

      Row() {
        Text(note.done === true ? '已完成' : (note.important === true ? '已标记' : '待处理'))
          .fontSize(10)
          .fontColor(note.done === true ? '#C2CDE5' : (note.important === true ? '#FFD1D1' : CAPSULE_LIGHT))
        Blank()
        Button(note.done === true ? '恢复' : '完成')
          .onClick(() => { this.toggleNote(note.id); })
        .fontSize(10)
        .fontColor(INK)
        .backgroundColor('#FFFFFF14')
        .borderRadius(8)
        .height(28)
        .padding({ left: 7, right: 7 })
        Button(note.important === true ? '取消标记' : '标记')
          .onClick(() => { this.toggleImportant(note.id); })
        .fontSize(10)
        .fontColor(INK)
        .backgroundColor('#FFFFFF14')
        .borderRadius(8)
        .height(28)
        .padding({ left: 7, right: 7 })
        .margin({ left: 5 })
        Button('编辑')
          .onClick(() => { this.editNote(note); })
        .fontSize(10)
        .fontColor(INK)
        .backgroundColor('#FFFFFF14')
        .borderRadius(8)
        .height(28)
        .padding({ left: 7, right: 7 })
        .margin({ left: 5 })
        Button('删除')
          .onClick(() => { this.deleteNote(note.id); })
        .fontSize(10)
        .fontColor('#FFE0DC')
        .backgroundColor('#FFFFFF14')
        .borderRadius(8)
        .height(28)
        .padding({ left: 7, right: 7 })
        .margin({ left: 5 })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .margin({ top: 10 })
    }
    .width('100%')
    .padding(14)
    .margin({ bottom: 9 })
    .borderRadius(16)
    .backgroundColor(note.done === true ? '#40538FC0' : '#647FD9F0')
    .draggable(true)
    .gesture(LongPressGesture({ duration: 480 })
      .onAction(() => this.openBigBang(note.text)))
    .onDragStart((event: DragEvent) => {
      event.setData(this.capsuleDragData(note.text));
      return { extraInfo: note.id.toString() };
    })
    .border({
      width: 1,
      color: note.done === true ? '#AAB6D840' : (note.important === true ? '#FFB4B470' : '#B8C9FF60')
    })
  }

  @Builder
  private notesPanel() {
    Column() {
      Row() {
        Image($rawfile('smartisan-mark.png'))
          .width(28)
          .height(28)
          .borderRadius(8)
        Column() {
          Text('闪念胶囊')
            .fontSize(22)
            .fontColor(INK)
            .fontWeight(FontWeight.Medium)
          Text('灵感先装进来，稍后再慢慢整理')
            .fontSize(11)
            .fontColor(MUTED)
            .margin({ top: 4 })
        }
        .alignItems(HorizontalAlign.Start)
        .margin({ left: 11 })

        Blank()

        Button('收起')
          .onClick(() => { this.notesOpen = false; })
        .fontSize(11)
        .fontColor(INK)
        .backgroundColor('#FFFFFF0C')
        .borderRadius(10)
        .height(32)
        .padding({ left: 11, right: 11 })
      }
      .width('100%')

      Row() {
        Button(`进行中 · ${this.activeNoteCount()}`)
          .onClick(() => { this.noteFilter = 'active'; })
        .fontSize(11)
        .fontColor(this.noteFilter === 'active' ? CAPSULE_LIGHT : MUTED)
        .backgroundColor(this.noteFilter === 'active' ? '#7189DD35' : '#FFFFFF08')
        .borderRadius(10)
        .height(32)
        .layoutWeight(1)
        Button(`已完成 · ${this.doneNoteCount()}`)
          .onClick(() => { this.noteFilter = 'done'; })
        .fontSize(11)
        .fontColor(this.noteFilter === 'done' ? CAPSULE_LIGHT : MUTED)
        .backgroundColor(this.noteFilter === 'done' ? '#7189DD35' : '#FFFFFF08')
        .borderRadius(10)
        .height(32)
        .layoutWeight(1)
        .margin({ left: 8 })
      }
      .width('100%')
      .margin({ top: 16, bottom: 12 })

      Column() {
        Row() {
          Text(this.editingNoteId === undefined ? '新闪念' : '编辑闪念')
            .fontSize(11)
            .fontColor(CAPSULE_LIGHT)
          Blank()
          Text(`${this.noteDraft.length} 字`)
            .fontSize(10)
            .fontColor(FAINT)
        }
        .width('100%')

        TextArea({ placeholder: '此刻想到了什么？', text: this.noteDraft })
          .width('100%')
          .height(78)
          .maxLength(1000)
          .backgroundColor('#FFFFFF08')
          .borderRadius(16)
          .fontColor(INK)
          .fontSize(14)
          .placeholderColor(FAINT)
          .margin({ top: 9 })
          .onChange((value: string) => {
            this.noteDraft = value
          })

        Row() {
          if (this.editingNoteId !== undefined) {
            Button('取消编辑')
              .onClick(() => { this.cancelNoteEdit(); })
            .fontSize(11)
            .fontColor(MUTED)
            .backgroundColor('#00000000')
            .height(32)
          }
          Blank()
          Button(this.editingNoteId === undefined ? '收进胶囊' : '更新胶囊')
            .onClick(() => { this.saveNote(); })
          .fontSize(12)
          .fontColor(Color.White)
          .backgroundColor(CAPSULE)
          .borderRadius(11)
          .height(34)
          .padding({ left: 15, right: 15 })
          .enabled(this.noteDraft.trim().length > 0)
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        .margin({ top: 7 })
      }
      .width('100%')
      .padding(14)
      .borderRadius(19)
      .backgroundColor('#7189DD14')
      .border({ width: 1, color: '#8FA9FF50' })

      Row() {
        Text(this.noteFilter === 'active' ? '进行中的闪念' : '已完成的闪念')
          .fontSize(11)
          .fontColor(MUTED)
        Blank()
        Text('本机保存')
          .fontSize(10)
          .fontColor(FAINT)
      }
      .width('100%')
      .margin({ top: 16, bottom: 9 })

      Scroll() {
        Column() {
          if (this.filteredNotes().length === 0) {
            Column() {
              Text(this.noteFilter === 'active' ? '还没有未完成的闪念' : '还没有完成的闪念')
                .fontSize(13)
                .fontColor(INK)
              Text(this.noteFilter === 'active' ? '写下灵感，点击收进胶囊' : '处理完后可以在这里回看')
                .fontSize(11)
                .fontColor(FAINT)
                .margin({ top: 8 })
            }
            .width('100%')
            .padding({ top: 28, bottom: 28 })
          }
          ForEach(this.filteredNotes(), (note: QuickNote) => {
            this.capsuleCard(note)
          })
        }
        .width('100%')
        .padding({ right: 3 })
      }
      .width('100%')
      .layoutWeight(1)
      .constraintSize({ minHeight: 48 })
      .align(Alignment.TopStart)
      .scrollBar(BarState.Off)

      Text('闪念胶囊 · 最多保存 100 条')
        .fontSize(10)
        .fontColor(FAINT)
        .margin({ top: 10 })
    }
    .width(this.compact() ? '92%' : 460)
    .height(this.overlayHeight())
    .padding(22)
    .margin({ right: 16 })
    .borderRadius(25)
    .backgroundColor('#22262BF7')
    .border({ width: 1, color: '#8FA9FF45' })
    .shadow({ radius: 30, color: '#00000077', offsetX: -8, offsetY: 16 })
  }

  @Builder
  private appDetails(item: DesktopApp) {
    Column() {
      this.appIcon(item, 66)
      Text(item.name)
        .fontSize(22)
        .fontColor(INK)
        .fontWeight(FontWeight.Medium)
        .margin({ top: 15 })
      Text(item.bundleName)
        .fontSize(11)
        .fontColor(MUTED)
        .margin({ top: 7 })

      Row() {
        Button('打开')
          .onClick(() => { this.launch(item); })
        .fontSize(13)
        .fontColor(Color.White)
        .backgroundColor(ACCENT)
        .borderRadius(11)
        .height(39)

        Button(this.pins.includes(item.bundleName) ? '取消固定' : '固定到工作台')
          .onClick(() => { this.togglePin(item); })
        .fontSize(13)
        .fontColor(INK)
        .backgroundColor('#FFFFFF10')
        .borderRadius(11)
        .height(39)
        .margin({ left: 10 })
      }
      .margin({ top: 23 })
    }
    .width(this.compact() ? '88%' : 430)
    .padding(26)
    .borderRadius(21)
    .backgroundColor('#25292FF5')
    .border({ width: 1, color: '#FFFFFF20' })
    .shadow({ radius: 28, color: '#00000066', offsetX: 0, offsetY: 14 })
  }

  @Builder
  private crossDevicePanel() {
    Column() {
      Row() {
        Column() {
          Text('REVOLUTION III  /  TNT LINK')
            .fontSize(10)
            .fontColor('#C92A32')
            .letterSpacing(1.1)
          Text('无线 TNT')
            .fontSize(24)
            .fontColor('#202329')
            .fontWeight(FontWeight.Medium)
            .margin({ top: 5 })
        }
        .layoutWeight(1)
        Text('×')
          .fontSize(24)
          .fontColor('#202329')
          .width(36)
          .height(36)
          .textAlign(TextAlign.Center)
          .onClick(() => { this.crossDeviceOpen = false; })
      }
      .width('100%')
      .gesture(PanGesture()
        .onActionUpdate((event?: GestureEvent) => {
          if (event && event.offsetX > 56) {
            this.crossDeviceOpen = false;
          }
        }))

      Text(this.crossDevice.status)
        .fontSize(12)
        .fontColor('#555B66')
        .margin({ top: 20 })

      Button(this.crossDevice.discoveryEnabled ? '关闭局域网发现' : '开启局域网发现')
        .width('100%')
        .height(40)
        .fontSize(12)
        .backgroundColor(this.crossDevice.discoveryEnabled ? '#C92A3212' : '#202329')
        .fontColor(this.crossDevice.discoveryEnabled ? '#C92A32' : '#FFFFFF')
        .margin({ top: 12 })
        .onClick(() => {
          void CrossDeviceService.setDiscoveryEnabled(!this.crossDevice.discoveryEnabled).catch((error: Error) => {
            this.notify(error.message || '局域网发现设置失败');
          });
        })
      Text(this.crossDevice.discoveryStatus)
        .fontSize(10)
        .fontColor('#777D87')
        .width('100%')
        .margin({ top: 6 })

      if (this.crossDevice.discoveredDevices.length > 0) {
        Text('已发现手机')
          .fontSize(11)
          .fontColor('#202329')
          .fontWeight(FontWeight.Medium)
          .width('100%')
          .margin({ top: 12, bottom: 6 })
        ForEach(this.crossDevice.discoveredDevices.slice(0, 4), (device: CrossDeviceDiscoveredDevice) => {
          Row() {
            Column() {
              Text(device.name)
                .fontSize(11)
                .fontColor('#202329')
              Text(device.address)
                .fontSize(9)
                .fontColor('#858A93')
                .margin({ top: 2 })
            }
            .layoutWeight(1)
            Text('待配对')
              .fontSize(10)
              .fontColor('#777D87')
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 9, bottom: 9 })
          .margin({ top: 5 })
          .borderRadius(10)
          .backgroundColor('#FFFFFF8C')
        })
      }

      Column() {
        Text('手机配对码')
          .fontSize(10)
          .fontColor('#777D87')
        Text(this.crossDevice.pairingCode || '正在生成…')
          .fontSize(28)
          .fontColor('#202329')
          .fontWeight(FontWeight.Bold)
          .letterSpacing(4)
          .margin({ top: 4 })
        Text('手机与电脑连接同一局域网，在 Revolution 手机伴端中可自动发现电脑，也可手动输入 IP；配对仍需输入此配对码。桌面监听端口 18081，发现端口 18082。')
          .fontSize(11)
          .fontColor('#6B7079')
          .lineHeight(18)
          .margin({ top: 9 })
      }
      .width('100%')
      .padding(17)
      .margin({ top: 16 })
      .borderRadius(16)
      .backgroundColor('#FFFFFFB8')
      .border({ width: 1, color: '#20232914' })

      Row() {
        Text(this.crossDevice.paired ? `已连接 · ${this.crossDevice.phoneName}` : '尚未配对手机')
          .fontSize(12)
          .fontColor(this.crossDevice.paired ? '#277A4B' : '#777D87')
          .layoutWeight(1)
        if (this.crossDevice.paired) {
          Text('刷新应用')
            .fontSize(11)
            .fontColor('#C92A32')
            .padding({ left: 10, right: 10, top: 6, bottom: 6 })
            .borderRadius(8)
            .backgroundColor('#C92A3212')
            .onClick(() => CrossDeviceService.requestApps())
        }
      }
      .width('100%')
      .margin({ top: 16 })

      if (this.crossDevice.paired) {
        Button('选择文件发送到手机')
          .width('100%')
          .height(42)
          .fontSize(12)
          .margin({ top: 10 })
          .backgroundColor('#202329')
          .onClick(() => this.sendCrossDeviceFile())

        Text('手机应用')
          .fontSize(12)
          .fontColor('#202329')
          .fontWeight(FontWeight.Medium)
          .margin({ top: 20, bottom: 8 })

        Scroll() {
          Column({ space: 7 }) {
            if (this.crossDevice.apps.length === 0) {
              Text('等待手机返回应用列表…')
                .fontSize(11)
                .fontColor('#777D87')
                .width('100%')
                .padding({ top: 18, bottom: 18 })
                .textAlign(TextAlign.Center)
            }
            ForEach(this.crossDevice.apps, (app: CrossDeviceApp) => {
              Row() {
                Text(app.name)
                  .fontSize(12)
                  .fontColor('#202329')
                  .layoutWeight(1)
                Text('打开')
                  .fontSize(11)
                  .fontColor('#C92A32')
                  .padding({ left: 13, right: 13, top: 6, bottom: 6 })
                  .borderRadius(8)
                  .backgroundColor('#C92A3210')
                  .onClick(() => {
                    CrossDeviceService.launchApp(app);
                    this.notify(`已请求打开 ${app.name}`);
                  })
              }
              .width('100%')
              .padding({ left: 13, right: 10, top: 10, bottom: 10 })
              .borderRadius(11)
              .backgroundColor('#FFFFFF8C')
            })
          }
          .width('100%')
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .margin({ top: 2 })
      } else {
        Blank()
          .layoutWeight(1)
      }

      if (this.crossDevice.lastTransfer.length > 0) {
        Text(this.crossDevice.lastTransfer)
          .fontSize(11)
          .fontColor('#277A4B')
          .margin({ top: 12 })
      }
      if (this.crossDevice.receivedPath.length > 0) {
        Button('导出最近接收文件')
          .width('100%')
          .height(38)
          .fontSize(11)
          .margin({ top: 8 })
          .backgroundColor('#C92A3212')
          .fontColor('#C92A32')
          .onClick(() => this.exportCrossDeviceFile())
      }
      Text('当前支持局域网发现、配对、双向文件传输、在桌面请求打开手机应用。远程画面与输入注入仍需系统级能力，尚未作为已验证功能。')
        .fontSize(10)
        .fontColor('#858A93')
        .lineHeight(16)
        .margin({ top: 12 })
      Text('发现功能使用项目开放的 UDP 协议，不等同于华为分享、CastEngine 或私有软总线；其他平台需实现同一协议或使用伴端应用。')
        .fontSize(10)
        .fontColor('#858A93')
        .lineHeight(16)
        .margin({ top: 8 })
      Text('无线 TNT 使用明文局域网传输，尚未提供端到端加密。请勿在不可信网络中传输敏感文件；配对码与本机设置未加密保存。')
        .fontSize(10)
        .fontColor('#C92A32')
        .lineHeight(16)
        .margin({ top: 8 })
    }
    .width(this.compact() ? '92%' : 410)
    .height('100%')
    .padding(22)
    .backgroundBlurStyle(BlurStyle.Thick)
    .backgroundColor('#FCFBF8F2')
    .shadow({ radius: 28, color: '#00000044', offsetX: -8, offsetY: 0 })
  }

  @Builder
  private aiPanel() {
    Column() {
      Row() {
        Text('REVOLUTION III  /  AI')
          .fontSize(10)
          .fontColor(CAPSULE_LIGHT)
          .letterSpacing(1.2)
          .layoutWeight(1)
        Text('×')
          .fontSize(23)
          .fontColor(INK)
          .width(34)
          .height(34)
          .textAlign(TextAlign.Center)
          .onClick(() => this.closeAi())
      }
      .width('100%')
      .gesture(PanGesture()
        .onActionUpdate((event?: GestureEvent) => {
          if (event && event.offsetX > 56) {
            this.closeAi();
          }
        }))

      Row() {
        Text('对话')
          .fontSize(12)
          .fontColor(this.aiTab === 'chat' ? '#FFFFFF' : CAPSULE)
          .backgroundColor(this.aiTab === 'chat' ? INK : '#EFEDE8')
          .borderRadius(8)
          .padding({ left: 16, right: 16, top: 7, bottom: 7 })
          .onClick(() => {
            this.aiTab = 'chat';
            this.aiError = '';
          })
        Text('API 设置')
          .fontSize(12)
          .fontColor(this.aiTab === 'settings' ? '#FFFFFF' : CAPSULE)
          .backgroundColor(this.aiTab === 'settings' ? INK : '#EFEDE8')
          .borderRadius(8)
          .margin({ left: 8 })
          .padding({ left: 16, right: 16, top: 7, bottom: 7 })
          .onClick(() => {
            this.aiTab = 'settings';
            this.stopVoiceRecording(false);
            this.aiError = '';
          })
      }
      .width('100%')
      .margin({ top: 18, bottom: 16 })

      if (this.aiTab === 'chat') {
        Scroll(this.chatScroller) {
          Column({ space: 10 }) {
            if (this.aiMessages.length === 0) {
              Column() {
                Text('问点什么')
                  .fontSize(17)
                  .fontColor(INK)
                  .fontWeight(FontWeight.Medium)
                Text('云端流式讨论 · 键盘/语音双模 · 自动附加项目上下文')
                  .fontSize(11)
                  .fontColor(CAPSULE_LIGHT)
                  .textAlign(TextAlign.Center)
                  .margin({ top: 8 })
              }
              .width('100%')
              .padding({ top: 60 })
            }
            ForEach(this.aiMessages, (message: AiMessage) => {
              Column() {
                Text(message.role === 'user' ? '你' : 'Revolution III')
                  .fontSize(9)
                  .fontColor(CAPSULE_LIGHT)
                  .margin({ bottom: 4 })
                Text(message.content || (message.role === 'assistant' ? '思考中…' : ''))
                  .fontSize(12)
                  .fontColor(message.role === 'user' ? '#FFFFFF' : INK)
                  .backgroundColor(message.role === 'user' ? '#263248' : '#F1EFEA')
                  .borderRadius(12)
                  .padding({ left: 12, right: 12, top: 10, bottom: 10 })
                  .copyOption(CopyOptions.LocalDevice)
              }
              .width('100%')
              .alignItems(message.role === 'user' ? HorizontalAlign.End : HorizontalAlign.Start)
            }, (message: AiMessage) => message.id.toString())
          }
          .width('100%')
          .padding({ bottom: 12 })
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)

        TextInput({ placeholder: this.voiceRecording ? '正在录音，松开结束' : '输入消息…', text: this.aiDraft })
          .width('100%')
          .height(46)
          .padding({ left: 12, right: 12 })
          .backgroundColor('#F5F3EF')
          .borderRadius(12)
          .fontSize(12)
          .fontColor('#20232B')
          .onChange((value: string) => {
            this.aiDraft = value;
          })
          .allowDrop([UTD.UniformDataType.PLAIN_TEXT])
          .onDrop((event?: DragEvent) => {
            this.acceptCapsuleText(event);
          })
          .onSubmit(() => this.sendAiMessage())
        Row() {
          Text(this.aiBusy ? '停止' : '发送')
            .fontSize(12)
            .fontColor('#FFFFFF')
            .backgroundColor('#B3261E')
            .borderRadius(10)
            .padding({ left: 17, right: 17, top: 10, bottom: 10 })
            .onClick(() => {
              if (this.aiBusy) {
                this.stopAiRequest();
              } else {
                this.sendAiMessage();
              }
            })
          Text(this.voiceRecording ? '■ 结束' : '● 按住说话')
            .fontSize(11)
            .fontColor(this.voiceRecording ? '#B3261E' : INK)
            .border({ width: 1, color: this.voiceRecording ? '#B3261E' : '#C9C5BD' })
            .borderRadius(10)
            .margin({ left: 8 })
            .padding({ left: 14, right: 14, top: 9, bottom: 9 })
            .onTouch((event: TouchEvent) => {
              if (event.type === TouchType.Down) {
                this.toggleVoiceRecording();
              } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
                this.stopVoiceRecording();
              }
            })
        }
        .width('100%')
        .justifyContent(FlexAlign.End)
        .margin({ top: 10 })
        if (this.voiceTranscribing) {
          Text('正在识别语音…')
            .fontSize(10)
            .fontColor(CAPSULE_LIGHT)
            .margin({ top: 6 })
        }
      } else {
        Scroll() {
          Column() {
            Text('API 服务商')
              .fontSize(10)
              .fontColor(CAPSULE_LIGHT)
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(AI_PROVIDERS, (provider: AiProvider) => {
                Text(provider.name)
                  .fontSize(10)
                  .fontColor(this.aiConfig.provider === provider.id ? Color.White : INK)
                  .backgroundColor(this.aiConfig.provider === provider.id ? ACCENT : '#FFFFFF14')
                  .borderRadius(8)
                  .padding({ left: 10, right: 10, top: 7, bottom: 7 })
                  .margin({ right: 6, top: 6 })
                  .onClick(() => this.selectAiProvider(provider.id))
              })
            }
            .width('100%')
            .margin({ top: 5 })
            Text(this.aiProvider(this.aiConfig.provider).voice
              ? '语音功能需要服务商同时兼容音频转写与语音合成接口。'
              : '此预设用于文本对话；语音输入和回复请使用 OpenAI 或兼容音频接口的自定义服务。')
              .fontSize(9)
              .fontColor(CAPSULE_LIGHT)
              .margin({ top: 6 })
            Text('API 地址')
              .fontSize(10)
              .fontColor(CAPSULE_LIGHT)
            TextInput({ placeholder: 'https://api.openai.com/v1', text: this.aiConfig.baseUrl })
              .width('100%')
              .height(42)
              .margin({ top: 4 })
              .padding({ left: 11, right: 11 })
              .backgroundColor('#F5F3EF')
              .borderRadius(9)
              .fontSize(11)
              .fontColor('#20232B')
              .onChange((value: string) => {
                this.aiConfig.baseUrl = value;
              })
            Text('API Key')
              .fontSize(10)
              .fontColor(CAPSULE_LIGHT)
              .margin({ top: 12 })
            TextInput({ placeholder: '只保存在本机', text: this.aiConfig.apiKey })
              .width('100%')
              .height(42)
              .margin({ top: 4 })
              .padding({ left: 11, right: 11 })
              .backgroundColor('#F5F3EF')
              .borderRadius(9)
              .fontSize(11)
              .fontColor('#20232B')
              .type(InputType.Password)
              .onChange((value: string) => {
                this.aiConfig.apiKey = value;
              })
            Text('对话模型')
              .fontSize(10)
              .fontColor(CAPSULE_LIGHT)
              .margin({ top: 12 })
            TextInput({ placeholder: 'gpt-4o-mini', text: this.aiConfig.model })
              .width('100%')
              .height(42)
              .margin({ top: 4 })
              .padding({ left: 11, right: 11 })
              .backgroundColor('#F5F3EF')
              .borderRadius(9)
              .fontSize(11)
              .fontColor('#20232B')
              .onChange((value: string) => {
                this.aiConfig.model = value;
              })
            TextInput({ placeholder: '语音识别模型，例如 whisper-1', text: this.aiConfig.transcribeModel })
              .width('100%')
              .height(42)
              .margin({ top: 9 })
              .padding({ left: 11, right: 11 })
              .backgroundColor('#F5F3EF')
              .borderRadius(9)
              .fontSize(11)
              .fontColor('#20232B')
              .onChange((value: string) => {
                this.aiConfig.transcribeModel = value;
              })
            TextInput({ placeholder: '语音合成模型，例如 tts-1', text: this.aiConfig.ttsModel })
              .width('100%')
              .height(42)
              .margin({ top: 9 })
              .padding({ left: 11, right: 11 })
              .backgroundColor('#F5F3EF')
              .borderRadius(9)
              .fontSize(11)
              .fontColor('#20232B')
              .onChange((value: string) => {
                this.aiConfig.ttsModel = value;
              })
            TextInput({ placeholder: '语音音色，例如 alloy', text: this.aiConfig.ttsVoice })
              .width('100%')
              .height(42)
              .margin({ top: 9 })
              .padding({ left: 11, right: 11 })
              .backgroundColor('#F5F3EF')
              .borderRadius(9)
              .fontSize(11)
              .fontColor('#20232B')
              .onChange((value: string) => {
                this.aiConfig.ttsVoice = value;
              })
            Row() {
              Text('流式回复')
                .fontSize(12)
                .fontColor(INK)
                .layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: this.aiConfig.stream })
                .width(42)
                .height(24)
                .selectedColor('#B3261E')
                .onChange((isOn: boolean) => {
                  this.aiConfig.stream = isOn;
                })
            }
            .width('100%')
            .margin({ top: 16 })
            Row() {
              Text('自动语音回复')
                .fontSize(12)
                .fontColor(INK)
                .layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: this.aiConfig.voiceReply })
                .enabled(this.aiProvider(this.aiConfig.provider).voice)
                .width(42)
                .height(24)
                .selectedColor('#B3261E')
                .onChange((isOn: boolean) => {
                  this.aiConfig.voiceReply = isOn;
                })
            }
            .width('100%')
            .margin({ top: 8 })
            Text('CTO System Prompt')
              .fontSize(10)
              .fontColor(CAPSULE_LIGHT)
              .margin({ top: 16 })
            TextInput({ placeholder: '首席技术官提示词', text: this.aiConfig.systemPrompt })
              .width('100%')
              .height(112)
              .margin({ top: 4 })
              .padding({ left: 11, right: 11, top: 9, bottom: 9 })
              .backgroundColor('#F5F3EF')
              .borderRadius(9)
              .fontSize(11)
              .fontColor('#20232B')
              .textAlign(TextAlign.Start)
              .onChange((value: string) => {
                this.aiConfig.systemPrompt = value;
              })

            Text('Agent 权限')
              .fontSize(10)
              .fontColor(CAPSULE_LIGHT)
              .margin({ top: 16 })
            Row() {
              Text('工作区')
                .fontSize(12)
                .fontColor(this.aiConfig.permissionMode === 'workspace' ? Color.White : INK)
                .backgroundColor(this.aiConfig.permissionMode === 'workspace' ? ACCENT : '#FFFFFF14')
                .borderRadius(9)
                .padding({ left: 18, right: 18, top: 9, bottom: 9 })
                .layoutWeight(1)
                .onClick(() => {
                  this.aiConfig.permissionMode = 'workspace';
                })
              Text('完全访问')
                .fontSize(12)
                .fontColor(this.aiConfig.permissionMode === 'full' ? Color.White : INK)
                .backgroundColor(this.aiConfig.permissionMode === 'full' ? ACCENT : '#FFFFFF14')
                .borderRadius(9)
                .padding({ left: 18, right: 18, top: 9, bottom: 9 })
                .layoutWeight(1)
                .margin({ left: 8 })
                .onClick(() => {
                  this.aiConfig.permissionMode = 'full';
                })
            }
            .width('100%')
            .margin({ top: 5 })
            Text(this.aiConfig.permissionMode === 'workspace'
              ? '只读取默认工作区，不向父目录搜索 Git 仓库。'
              : '允许采集指定路径并向上查找 Git 仓库；当前 Context 功能仍为只读。')
              .fontSize(10)
              .fontColor(CAPSULE_LIGHT)
              .lineHeight(15)
              .margin({ top: 7 })

            Text('默认工作区')
              .fontSize(10)
              .fontColor(CAPSULE_LIGHT)
              .margin({ top: 14 })
            TextInput({ placeholder: '/home/duo/smartisan-duo', text: this.aiConfig.workspacePath })
              .width('100%')
              .height(42)
              .margin({ top: 4 })
              .padding({ left: 11, right: 11 })
              .backgroundColor('#F5F3EF')
              .borderRadius(9)
              .fontSize(11)
              .fontColor('#20232B')
              .onChange((value: string) => {
                this.aiConfig.workspacePath = value;
              })
            Row() {
              Text('选择目录')
                .fontSize(11)
                .fontColor(INK)
                .backgroundColor('#FFFFFF14')
                .borderRadius(8)
                .padding({ left: 14, right: 14, top: 8, bottom: 8 })
                .onClick(() => this.selectWorkspaceFolder())
              Text('预览 Context')
                .fontSize(11)
                .fontColor(Color.White)
                .backgroundColor(ACCENT)
                .borderRadius(8)
                .padding({ left: 14, right: 14, top: 8, bottom: 8 })
                .margin({ left: 8 })
                .onClick(() => this.refreshAiContextPreview())
            }
            .width('100%')
            .margin({ top: 8 })

            Row() {
              Text('每次提问采集 Git / README')
                .fontSize(12)
                .fontColor(INK)
                .layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: this.aiConfig.contextEnabled })
                .width(42)
                .height(24)
                .selectedColor('#B3261E')
                .onChange((isOn: boolean) => {
                  this.aiConfig.contextEnabled = isOn;
                })
            }
            .width('100%')
            .margin({ top: 14 })
            Text(this.aiContextStatus)
              .fontSize(10)
              .fontColor(CAPSULE_LIGHT)
              .lineHeight(15)
              .margin({ top: 7 })
            if (this.aiContextPreview.length > 0) {
              Text(this.aiContextPreview)
                .fontSize(9)
                .fontColor('#5E6270')
                .backgroundColor('#EEF0F5')
                .borderRadius(8)
                .padding(10)
                .margin({ top: 7 })
                .textAlign(TextAlign.Start)
                .copyOption(CopyOptions.LocalDevice)
            }

            Text('语音链路已内置：按住说话 → 云端转写 → 实时讨论 → 可选语音回复。API Key 只保存在本机 Preferences；对话、工作区上下文、录音及语音回复会发送到所配置的服务。')
              .fontSize(10)
              .fontColor(CAPSULE_LIGHT)
              .lineHeight(16)
              .margin({ top: 16, bottom: 16 })
            Button('保存配置')
              .width('100%')
              .height(40)
              .fontSize(12)
              .backgroundColor(INK)
              .onClick(() => this.saveAiConfig())
          }
          .width('100%')
          .padding({ top: 2, bottom: 10 })
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
      }

      if (this.aiError.length > 0) {
        Text(this.aiError)
          .fontSize(10)
          .fontColor('#B3261E')
          .lineHeight(15)
          .margin({ top: 8 })
      }
    }
    .width(this.aiPanelWidth())
    .height('100%')
    .padding(22)
    .offset({ x: this.aiPanelOffset })
    .animation({ duration: 220, curve: Curve.FastOutSlowIn })
    .backgroundBlurStyle(BlurStyle.Thick)
    .backgroundColor('#FCFBF8E8')
    .shadow({ radius: 28, color: '#00000044', offsetX: -8, offsetY: 0 })
  }

  build() {
    Stack() {
      Image($rawfile(this.wallpaper))
        .width('100%')
        .height('100%')
        .objectFit(ImageFit.Cover)

      Column() {
        if (this.tab === 'workspace') {
          this.workspaceView()
        } else if (this.tab === 'apps') {
          this.appsView()
        } else {
          Blank()
          Row() {
            this.tasksView()
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
          Blank()
        }

        Blank()

        if (!this.compact()) {
          Row() {
            this.dockButton('01', '应用', this.tab === 'apps', () => this.openApps())
            this.dockButton('03', '一步', this.tab === 'tasks' && this.taskViewMode === 'oneStep', () => this.showOneStep())

            Blank()

            Text('Wi-Fi')
              .fontSize(11)
              .fontColor(INK)
              .margin({ right: 15 })
            Text(this.clock)
              .fontSize(12)
              .fontColor(INK)
              .margin({ right: 15 })
            Text('100%')
              .fontSize(11)
              .fontColor(INK)
              .margin({ right: 2 })
          }
          .width('100%')
          .height(35)
          .padding({ left: 33, right: 33, bottom: 12 })
          .backgroundColor('#14171BB8')
          .alignItems(VerticalAlign.Bottom)
        }

        Scroll() {
          Row() {
            Image($rawfile('smartisan-mark.png'))
            .width(31)
            .height(31)
            .borderRadius(9)
            .onClick(() => this.openWorkspace())

          Divider()
            .height(28)
            .color(LINE)
            .margin({ left: 11, right: 11 })

          if (this.pinnedApps().length > 0) {
            ForEach(this.pinnedApps().slice(0, 5), (item: DesktopApp) => {
              Column() {
                this.appIcon(item, 35)
              }
              .width(44)
              .height(44)
              .borderRadius(12)
              .justifyContent(FlexAlign.Center)
              .onClick(() => this.launch(item))
            })

            Divider()
              .height(28)
              .color(LINE)
              .margin({ left: 11, right: 11 })
          }

          this.dockButton('01', '工作台', this.tab === 'workspace', () => this.openWorkspace())
          this.dockButton('02', '应用', this.tab === 'apps', () => this.openApps())
          this.dockButton('03', '一步', this.tab === 'tasks' && this.taskViewMode === 'oneStep', () => this.showOneStep())

          Divider()
            .height(28)
            .color(LINE)
            .margin({ left: 11, right: 11 })

          this.dockButton('04', '闪念胶囊', this.notesOpen, () => this.openNotes())
          this.dockButton('05', '搜索', this.searchOpen, () => this.openSearch())
          this.dockButton('06', 'AI 助手', this.aiOpen, () => this.openAi())
          this.dockButton('07', '无线 TNT', this.crossDeviceOpen, () => this.openCrossDevice())
          }
        }
        .width('98%')
        .height(76)
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .padding({ left: 12, right: 12 })
        .margin({ bottom: 14 })
        .borderRadius(22)
        .backgroundColor('#171A1FE8')
        .border({ width: 1, color: '#FFFFFF1C' })
        .shadow({ radius: 20, color: '#00000055', offsetX: 0, offsetY: 8 })
      }
      .width('100%')
      .height('100%')

      if (this.toast) {
        Text(this.toast)
          .fontSize(12)
          .fontColor(INK)
          .padding({ top: 10, bottom: 10, left: 17, right: 17 })
          .borderRadius(12)
          .backgroundColor('#15181DE8')
          .border({ width: 1, color: LINE })
          .position({ x: this.compact() ? 24 : this.screenWidth / 2 - 110, y: this.screenHeight - 116 })
      }

      if (this.selected !== undefined) {
        Stack() {
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor('#090B0FB8')
            .onClick(() => {
              this.selected = undefined
            })
          Column() {
            this.appDetails(this.selected as DesktopApp)
          }
          .hitTestBehavior(HitTestMode.Block)
        }
        .width('100%')
        .height('100%')
      }

      if (this.searchOpen) {
        Stack() {
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor('#090B0FC4')
            .onClick(() => {
              this.searchOpen = false
            })
          Column() {
            this.searchPanel()
          }
          .hitTestBehavior(HitTestMode.Block)
        }
        .width('100%')
        .height('100%')
      }

      if (this.notesOpen) {
        Stack({ alignContent: Alignment.End }) {
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor('#090B0FC4')
            .onClick(() => {
              this.notesOpen = false
            })
          Column() {
            this.notesPanel()
          }
          .hitTestBehavior(HitTestMode.Block)
        }
        .width('100%')
        .height('100%')
      }

      if (this.bangOpen) {
        Stack() {
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor('#090B0FC8')
            .onClick(() => { this.bangOpen = false; })
          Column() {
            Row() {
              Column() {
                Text('大爆炸')
                  .fontSize(18)
                  .fontColor(INK)
                  .fontWeight(FontWeight.Medium)
                Text('点按词语复制，随后拖入任意输入框')
                  .fontSize(10)
                  .fontColor(MUTED)
                  .margin({ top: 4 })
              }
              .alignItems(HorizontalAlign.Start)
              Blank()
              Button('关闭')
                .fontSize(10)
                .fontColor(INK)
                .height(28)
                .backgroundColor('#FFFFFF14')
                .onClick(() => { this.bangOpen = false; })
            }
            .width('100%')
            Text(this.bangSource)
              .fontSize(10)
              .fontColor(FAINT)
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .margin({ top: 10, bottom: 12 })
            Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start }) {
              ForEach(this.bangWords, (word: string) => {
                Text(word)
                  .fontSize(13)
                  .fontColor(INK)
                  .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                  .margin({ right: 7, bottom: 7 })
                  .borderRadius(9)
                  .backgroundColor('#FFFFFF14')
                  .border({ width: 1, color: LINE })
                  .onClick(() => { void this.copyBangWord(word); })
              }, (word: string) => word)
            }
            .width('100%')
          }
          .width(this.compact() ? '90%' : 460)
          .padding(18)
          .borderRadius(20)
          .backgroundBlurStyle(BlurStyle.Thick)
          .backgroundColor('#FCFBF8F2')
          .border({ width: 1, color: '#FFFFFF38' })
          .hitTestBehavior(HitTestMode.Block)
        }
        .width('100%')
        .height('100%')
      }

      if (!this.aiPanelMounted && !this.crossDeviceOpen) {
        Column() {
          Text('T')
            .fontSize(10)
            .fontColor(Color.White)
            .fontWeight(FontWeight.Medium)
          Text('N')
            .fontSize(10)
            .fontColor(Color.White)
            .fontWeight(FontWeight.Medium)
            .margin({ top: 2 })
        }
        .width(28)
        .height(62)
        .justifyContent(FlexAlign.Center)
        .borderRadius({ topLeft: 14, bottomLeft: 14, topRight: 0, bottomRight: 0 })
        .backgroundColor(this.crossDevice.paired ? '#277A4BE8' : '#343A43E8')
        .border({ width: 1, color: '#FFFFFF24' })
        .shadow({ radius: 14, color: '#00000055', offsetX: -4, offsetY: 0 })
        .position({ x: this.screenWidth - 28, y: this.screenHeight / 2 - 112 })
        .gesture(PanGesture()
          .onActionUpdate((event?: GestureEvent) => {
            if (event && event.offsetX < -30) {
              this.openCrossDevice();
            }
          }))
        .onClick(() => this.openCrossDevice())
      }

      if (!this.aiPanelMounted && !this.crossDeviceOpen) {
        Column() {
          Text('A')
            .fontSize(10)
            .fontColor(Color.White)
            .fontWeight(FontWeight.Medium)
          Text('I')
            .fontSize(10)
            .fontColor(Color.White)
            .fontWeight(FontWeight.Medium)
            .margin({ top: 2 })
        }
        .width(28)
        .height(72)
        .justifyContent(FlexAlign.Center)
        .borderRadius({ topLeft: 14, bottomLeft: 14, topRight: 0, bottomRight: 0 })
        .backgroundColor('#C92A32E8')
        .border({ width: 1, color: '#FFFFFF24' })
        .shadow({ radius: 14, color: '#00000055', offsetX: -4, offsetY: 0 })
        .position({ x: this.screenWidth - 28, y: this.screenHeight / 2 - 36 })
        .gesture(PanGesture()
          .onActionUpdate((event?: GestureEvent) => {
            if (event && event.offsetX < -30) {
              this.openAi();
            }
          }))
        .onClick(() => this.openAi())
      }

      if (this.crossDeviceOpen) {
        Stack({ alignContent: Alignment.End }) {
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor('#090B0F88')
            .onClick(() => { this.crossDeviceOpen = false; })
          Column() {
            this.crossDevicePanel()
          }
          .hitTestBehavior(HitTestMode.Block)
        }
        .width('100%')
        .height('100%')
      }

      if (this.aiPanelMounted) {
        Stack({ alignContent: Alignment.End }) {
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor('#090B0F88')
            .onClick(() => this.closeAi())
          Column() {
            this.aiPanel()
          }
          .hitTestBehavior(HitTestMode.Block)
        }
        .width('100%')
        .height('100%')
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#181B20')
    .gesture(LongPressGesture({ duration: 650 })
      .onAction(() => this.startTalk())
      .onActionEnd(() => this.stopTalk())
      .onActionCancel(() => this.stopTalk()))
    .onTouch((event: TouchEvent) => {
      this.handlePadGesture(event);
    })
    .onAreaChange((_previous: Area, area: Area) => {
      if (typeof area.width !== 'number' || typeof area.height !== 'number') {
        return;
      }
      if (area.width !== this.screenWidth || area.height !== this.screenHeight) {
        this.screenWidth = area.width;
        this.screenHeight = area.height;
      }
    })
    .onKeyEvent((event: KeyEvent) => {
      this.handleKey(event)
    })
  }
}
