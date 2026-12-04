// SPDX-License-Identifier: Apache-2.0
import app from '@system.app';
import curves from '@ohos.curves';
import font from '@ohos.font';
import missionManager from '@ohos.app.ability.missionManager';
import preferences from '@ohos.data.preferences';
import http from '@ohos.net.http';
import media from '@ohos.multimedia.media';
import fs from '@ohos.file.fs';
import util from '@ohos.util';
import hilog from '@ohos.hilog';
import abilityAccessCtrl from '@ohos.abilityAccessCtrl';
import picker from '@ohos.file.picker';
import pasteboard from '@ohos.pasteboard';
import { KeyCode } from '@ohos.multimodalInput.keyCode';
import { BusinessError } from '@ohos.base';
import UDC from '@ohos.data.unifiedDataChannel';
import UTD from '@ohos.data.uniformTypeDescriptor';
import batteryInfo from '@ohos.batteryInfo';
import window from '@ohos.window';
import common from '@ohos.app.ability.common';
import wallpaper from '@ohos.wallpaper';
import image from '@ohos.multimedia.image';
import systemParameter from '@ohos.systemparameter';
import systemDateTime from '@ohos.systemDateTime';
import statvfs from '@ohos.file.statvfs';
import process from '@ohos.process';
import appManager from '@ohos.app.ability.appManager';
import deviceInfo from '@ohos.deviceInfo';
import bundleManager from '@ohos.bundle.bundleManager';
import installer from '@ohos.bundle.installer';
import { Permissions } from '@ohos.abilityAccessCtrl';
import { AppDescriptor, DesktopServices, FloatingWindowBounds } from "../services/DesktopServices";
import { CrossDeviceService, CrossDeviceSnapshot } from '../services/CrossDeviceService';
import { CrossDeviceApp, CrossDeviceDiscoveredDevice } from '../services/CrossDeviceProtocol';
import {
  AgentContextConfig,
  AgentPermissionMode,
  WorkspaceContext,
  WorkspaceContextService
} from '../services/WorkspaceContextService';

type DesktopTab = 'workspace' | 'apps' | 'tasks';

// Motion language: Apple-like springs. Transitions animate transforms and
// opacity only, so frames stay compositor-cheap on the software renderer.
const R3_SPRING = curves.springMotion(0.40, 0.86);
const R3_SOFT = curves.springMotion(0.50, 0.94);
const R3_GENIE = curves.springMotion(0.42, 0.82);

function r3Fade(): TransitionEffect {
  return TransitionEffect.opacity(0)
    .animation({ duration: 240, curve: R3_SOFT });
}

function r3Rise(distance: number): TransitionEffect {
  return TransitionEffect.opacity(0)
    .combine(TransitionEffect.translate({ y: distance }))
    .combine(TransitionEffect.scale({ x: 0.985, y: 0.985 }))
    .animation({ duration: 340, curve: R3_SPRING });
}

function r3SlideX(distance: number): TransitionEffect {
  return TransitionEffect.opacity(0)
    .combine(TransitionEffect.translate({ x: distance }))
    .combine(TransitionEffect.scale({ x: 0.99, y: 0.99 }))
    .animation({ duration: 300, curve: R3_SPRING });
}

// macOS genie approximation: the card narrows faster than it shortens, sinks
// toward the dock and dissolves. Same curve both ways reads as unfold/refold.
function r3Genie(): TransitionEffect {
  return TransitionEffect.opacity(0)
    .combine(TransitionEffect.scale({ x: 0.16, y: 0.22, centerX: '50%', centerY: '100%' }))
    .combine(TransitionEffect.translate({ y: 320 }))
    .animation({ duration: 380, curve: R3_GENIE });
}

// Menus grow out of their anchor corner instead of fading in place.
function r3Pop(): TransitionEffect {
  return TransitionEffect.opacity(0)
    .combine(TransitionEffect.scale({ x: 0.92, y: 0.92, centerX: '0%', centerY: '0%' }))
    .combine(TransitionEffect.translate({ y: -6 }))
    .animation({ duration: 260, curve: R3_SPRING });
}

const DEFAULT_WALLPAPER: string = 'tnt-desktop-wallpaper.jpg';
const GLASS_BG: string = '#4DFFFFFF';
const DOCK_BG: string = '#3BFFFFFF';
const CONTROL_TILES: string[][] = [
  ['airplane', '飞行模式'],
  ['net', '无线 TNT'],
  ['awake', '屏幕常亮'],
  ['eye', '夜间护眼'],
  ['blue', '蓝光过滤'],
  ['vpn', 'VPN'],
  ['hotspot', '个人热点'],
  ['bt', '蓝牙'],
  ['location', '定位服务'],
  ['caption', '实时字幕'],
  ['read', '阅读模式'],
  ['shot', '屏幕截图'],
  ['record', '录音模式'],
  ['mute', '静音'],
  ['dark', '深色'],
  ['airdrop', '隔空投送']
];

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

interface OverviewShot {
  missionId: number;
  bundleName: string;
  label: string;
  ratio: number;
  pixel?: image.PixelMap;
  closable: boolean;
}

interface QuickNote {
  id: number;
  text: string;
  createdAt: string;
  updatedAt?: string;
  done?: boolean;
  important?: boolean;
  category?: number;
  audio?: string;
}

interface OverlayNote {
  id: number;
  text: string;
  time: string;
  done: boolean;
  important: boolean;
  category: number;
  audio: string;
}

interface SmMmsMessage {
  out: boolean;
  text: string;
  time: string;
}

interface SmMmsThread {
  id: number;
  name: string;
  snippet: string;
  time: string;
  unread: number;
  tint: string;
  msgs: SmMmsMessage[];
}

interface SmContact {
  name: string;
  phone: string;
  mail: string;
  section: string;
  tint: string;
}

interface SmNote {
  id: number;
  title: string;
  body: string;
  time: string;
  fav: boolean;
}

interface SmSong {
  title: string;
  artist: string;
  album: string;
  duration: string;
}

interface SmAlarm {
  time: string;
  label: string;
  repeat: string;
  on: boolean;
}

interface SmMail {
  sender: string;
  subject: string;
  snippet: string;
  time: string;
  body: string;
  unread: boolean;
  tint: string;
}

interface SmRecording {
  name: string;
  duration: string;
  time: string;
}

interface SmVideo {
  title: string;
  poster: string;
  duration: string;
}

interface DragPayload {
  text: string;
  files: string[];
}

interface SysProcess {
  pid: number;
  name: string;
  memKb: number;
  cpu: number;
  system: boolean;
  state: string;
  missionId?: number;
  bundleName?: string;
}

interface DesktopFileEntry {
  name: string;
  size: number;
  kind: string;
  path?: string;
  mtime?: number;
}

interface FileHit {
  name: string;
  path: string;
  kind: string;
  snippet: string;
  size: number;
}

interface SysDisk {
  label: string;
  mount: string;
  total: number;
  free: number;
}

interface SysDevice {
  group: string;
  name: string;
  detail: string;
  alert?: boolean;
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

interface AiCleanPlan {
  delete?: string[];
  summary?: string;
}

interface AiChatMessage {
  role: string;
  content: string;
}

interface AiChatPayload {
  model: string;
  stream: boolean;
  messages: AiChatMessage[];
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
  'com.ohos.note',
  'com.ohos.photos'
];

// Smartisan original icon set (SmartisanLauncher 1.5.8 icon library, Mulan PSL v2),
// copied into rawfile as sa-*.png. Bundle names verified against the installed image.
const SA_ICON_BUNDLES: Record<string, string> = {
  'com.ohos.settings': 'sa-settings.png',
  'com.ohos.photos': 'sa-gallery.png',
  'com.ohos.note': 'sa-notes.png',
  'com.ohos.mms': 'sa-mms.png',
  'com.ohos.contacts': 'sa-phone.png',
  'com.ohos.contactsdataability': 'sa-phone.png',
  'com.ohos.callui': 'sa-phone.png',
  'com.ohos.camera': 'sa-camera.png',
  'com.ohos.browser': 'sa-browser.png',
  'com.ohos.nweb': 'sa-browser.png',
  'com.android.browser': 'sa-browser.png',
  'com.smartisanos.music': 'sa-music.png',
  'com.smartisanos.clock': 'sa-clock.png',
  'com.smartisanos.notes': 'sa-notes.png',
  'com.smartisanos.weather': 'sa-weather.png',
  'com.smartisanos.filemanager': 'sa-files.png',
  'com.smartisanos.calculator': 'sa-calc.png',
  'com.smartisanos.appstore': 'sa-store.png',
  'com.smartisanos.recorder': 'sa-recorder.png',
  'com.smartisanos.voice': 'sa-voice.png',
  'com.smartisanos.quicksearch': 'sa-search.png',
  'com.smartisanos.handinhand': 'sa-onestep.png',
  'com.smartisanos.ideapills': 'sa-pills.png',
  'com.smartisanos.textboom': 'sa-boom.png',
  'com.smartisanos.sidebar': 'sa-sidebar.png',
  'com.smartisanos.previewer': 'sa-previewer.png',
  'com.smartisanos.videoplayerproject': 'sa-video.png',
  'com.revolution.filemanager': 'sa-files.png',
  'com.revolution.handshaker': 'sm-hs-icon.png',
  'com.android.calendar': 'sa-calendar.png',
  'com.android.email': 'sa-mail.png',
  'com.android.calculator2': 'sa-calc.png'
};

const SA_ICON_NAMES: Record<string, string> = {
  '设置': 'sa-settings.png',
  'settings': 'sa-settings.png',
  '图库': 'sa-gallery.png',
  '相册': 'sa-gallery.png',
  '照片': 'sa-gallery.png',
  'photos': 'sa-gallery.png',
  'gallery': 'sa-gallery.png',
  '备忘录': 'sa-notes.png',
  '便签': 'sa-notes.png',
  '笔记': 'sa-notes.png',
  'notes': 'sa-notes.png',
  'note': 'sa-notes.png',
  '信息': 'sa-mms.png',
  '短信': 'sa-mms.png',
  'messages': 'sa-mms.png',
  'mms': 'sa-mms.png',
  '联系人': 'sa-phone.png',
  '通讯录': 'sa-phone.png',
  '电话': 'sa-phone.png',
  '拨号': 'sa-phone.png',
  'contacts': 'sa-phone.png',
  'phone': 'sa-phone.png',
  'dialer': 'sa-phone.png',
  '相机': 'sa-camera.png',
  'camera': 'sa-camera.png',
  '浏览器': 'sa-browser.png',
  'browser': 'sa-browser.png',
  '音乐': 'sa-music.png',
  'music': 'sa-music.png',
  '时钟': 'sa-clock.png',
  '闹钟': 'sa-clock.png',
  'clock': 'sa-clock.png',
  '天气': 'sa-weather.png',
  'weather': 'sa-weather.png',
  '文件': 'sa-files.png',
  '文件管理': 'sa-files.png',
  'files': 'sa-files.png',
  '计算器': 'sa-calc.png',
  'calculator': 'sa-calc.png',
  '应用商店': 'sa-store.png',
  '商店': 'sa-store.png',
  'store': 'sa-store.png',
  'handshaker': 'sm-hs-icon.png',
  'handshaker pro': 'sm-hs-icon.png',
  '邮件': 'sa-mail.png',
  '邮箱': 'sa-mail.png',
  'mail': 'sa-mail.png',
  'email': 'sa-mail.png',
  '录音机': 'sa-recorder.png',
  '录音': 'sa-recorder.png',
  'recorder': 'sa-recorder.png',
  '语音助手': 'sa-voice.png',
  '语音': 'sa-voice.png',
  'voice': 'sa-voice.png',
  '搜索': 'sa-search.png',
  '搜索工具': 'sa-search.png',
  'search': 'sa-search.png',
  '一步': 'sa-onestep.png',
  '闪念胶囊': 'sa-pills.png',
  '胶囊': 'sa-pills.png',
  '大爆炸': 'sa-boom.png',
  '侧边栏': 'sa-sidebar.png',
  '预览': 'sa-previewer.png',
  '视频': 'sa-video.png',
  '视频播放器': 'sa-video.png',
  '日历': 'sa-calendar.png',
  'calendar': 'sa-calendar.png',
  'video': 'sa-video.png',
  'player': 'sa-video.png'
};

const INK = '#F5F2EC';
const MUTED = '#B9B5AE';
const FAINT = '#87857F';
const ACCENT = '#C92A32';
const CAPSULE = '#7189DD';
const CAPSULE_LIGHT = '#B9C9FF';
const PANEL_INK = '#0A0C0F';
const PANEL_MUTED = '#2A2D33';
const PANEL_FAINT = '#4A4E55';
const PANEL_CHIP = '#0F000000';
const PANEL_LINE = '#1A000000';
const PANEL_BLUE = '#3157C8';
const WIN_SURFACE = '#F4F6FA';
const WIN_TITLE = '#FAFBFD';
const WIN_INK = '#171A20';
const WIN_MUTED = '#5B6470';
const WIN_FAINT = '#8A929E';
const WIN_LINE = '#D9DEE7';
const WIN_ROW_ALT = '#EDF1F6';
const WIN_ACCENT = '#2F6FE4';
// SmartisanOS 6.x light chrome, decoded from R1 V6.0.4 firmware
// (SettingsSmartisan.apk / ContactsSmartisan.apk / framework-smartisanos-res.apk):
// window bg win_background.9.png #F5F5F5, list items #FFFFFF, divider #14000000.
const SM_BG = '#F5F5F5';
const SM_CARD = '#FFFFFF';
const SM_INK = '#CC000000';
const SM_SUB = '#80000000';
const SM_LINE = '#14000000';
const SM_CHEV = '#B3B3B3';
const SM_ACCENT = '#5079D9';
const SM_BLUE = '#6F97EE';
const SM_ROW_H = 60;
const SM_ICON = 26;
const SM_GREEN = '#00C853';
// NotesSmartisan.apk: paper texture note_background.png, ink #6E482F, time #B9A691.
const NOTE_INK = '#6E482F';
const NOTE_TIME = '#B9A691';
const NOTE_LINE = '#33B9956B';
// CalculatorSmartisan.apk: bg #E5E4E3, white keys #F3F2EF, grey keys #707070,
// memory keys #434341, equals #F77E4D.
const CALC_BG = '#E5E4E3';
const CALC_WHITE = '#F3F2EF';
const CALC_GREY = '#707070';
const CALC_BLACK = '#434341';
const CALC_ORANGE = '#F77E4D';
// MmsSmartisan.apk: conversation date #567ACE, subject #999999, draft #D44D44.
const MMS_BLUE = '#567ACE';
const MMS_SUB = '#999999';
const MMS_DRAFT = '#D44D44';
// MusicPlayer.apk: title #515257, small #A4A7AC, accent #CA4549.
const MU_INK = '#515257';
const MU_SUB = '#A4A7AC';
const MU_ACCENT = '#CA4549';
// WeatherSmartisan.apk light text ramp #9A000000 / #66000000, highlight #E65C53.
const WX_INK = '#9A000000';
const WX_SUB = '#66000000';
const WX_HI = '#E65C53';
const TOUCH_PAD_SOURCE = 2;
const LINE = '#16FFFFFF';

// Transpiled 1:1 from Android TNT 2.0 (LauncherSmartisanNew.apk,
// assets/layout/landscape/1920dpX1080dp/20/layout.xml — the official
// Smartisan R1 "trident" 8.1.0 desktop spec, 1920x1080, 1dp = 1px):
//   cell_width 78dp / cell_height 110dp / icon_size_origin 44dp /
//   icon_size_with_shadow 54dp / icon_offset_y 6dp / text_font_size 12dp.
// Dock follows the user's reference screenshot: no panel, 12 app slots + all-apps,
// 44dp icons on a 60dp pitch, sitting just above the screen edge.
// Runtime scale = min(w/1920, h/1080).
const TNT_CELL_W = 78;
const TNT_CELL_H = 110;
const TNT_ICON = 44;
const TNT_ICON_SHADOW = 54;
const TNT_ICON_OFFSET_Y = 6;
const TNT_FONT = 12;
const TNT_DOCK_COUNT = 12;
const TNT_DOCK_W = 60;
const TNT_DOCK_CELL_H = 64;
const TNT_FONT_FAMILY = 'SmartisanSans';
const NOTE_STATE_FILE = 'duo_flash_capsules.json';
const CONTROL_STATE_FILE = 'duo_control_state.json';

@Entry
@Component
struct EntryView {
  @State apps: DesktopApp[] = [];
  @State icons: Record<string, string> = {};
  private saResource: Record<string, Resource> = {
    'sa-settings.png': $rawfile('sa-settings.png'),
    'sa-gallery.png': $rawfile('sa-gallery.png'),
    'sa-notes.png': $rawfile('sa-notes.png'),
    'sa-mms.png': $rawfile('sa-mms.png'),
    'sa-phone.png': $rawfile('sa-phone.png'),
    'sa-camera.png': $rawfile('sa-camera.png'),
    'sa-browser.png': $rawfile('sa-browser.png'),
    'sa-music.png': $rawfile('sa-music.png'),
    'sa-clock.png': $rawfile('sa-clock.png'),
    'sa-weather.png': $rawfile('sa-weather.png'),
    'sa-files.png': $rawfile('sa-files.png'),
    'sa-calc.png': $rawfile('sa-calc.png'),
    'sa-store.png': $rawfile('sa-store.png'),
    'sa-mail.png': $rawfile('sa-mail.png'),
    'sa-recorder.png': $rawfile('sa-recorder.png'),
    'sa-voice.png': $rawfile('sa-voice.png'),
    'sa-search.png': $rawfile('sa-search.png'),
    'sa-onestep.png': $rawfile('sa-onestep.png'),
    'sa-pills.png': $rawfile('sa-pills.png'),
    'sa-boom.png': $rawfile('sa-boom.png'),
    'sa-sidebar.png': $rawfile('sa-sidebar.png'),
    'sa-previewer.png': $rawfile('sa-previewer.png'),
    'sa-video.png': $rawfile('sa-video.png'),
    'sa-calendar.png': $rawfile('sa-calendar.png'),
    'sa-qsshot.png': $rawfile('sa-qsshot.png'),
    'sa-launcher.png': $rawfile('sa-launcher.png'),
    'sm-hs-icon.png': $rawfile('sm-hs-icon.png')
  };
  @State pins: string[] = [];
  @State tasks: DesktopTask[] = [];
  @State tab: DesktopTab = 'workspace';
  @State query: string = '';
  @State drawerBoard: number = 0;
  @State overviewOpen: boolean = false;
  @State overviewShots: OverviewShot[] = [];
  @State overviewLoading: boolean = false;
  @State selected: DesktopApp | undefined = undefined;
  @State searchOpen: boolean = false;
  @State notesOpen: boolean = false;
  @State crossDeviceOpen: boolean = false;
  @State crossDevice: CrossDeviceSnapshot = CrossDeviceService.getSnapshot();
  @State aiOpen: boolean = false;
  @State aiPanelMounted: boolean = false;
  @State aiTab: 'chat' | 'settings' = 'chat';
  @State aiConfig: AiConfig = createDefaultAiConfig();
  @State @Watch('syncOverlayAi') aiMessages: AiMessage[] = [];
  @State aiDraft: string = '';
  @State @Watch('syncOverlayAi') aiBusy: boolean = false;
  @State @Watch('syncOverlayAi') aiError: string = '';
  @State aiPanelOffset: number = 0;
  private aiPanelHiddenX: number = 9999;
  private aiSwipeStartX: number = -1;
  private aiSwipeStartOffset: number = 0;
  private aiSwipeActive: boolean = false;
  @State aiContextStatus: string = '尚未采集项目上下文';
  @State aiContextPreview: string = '';
  @State aiCollectingContext: boolean = false;
  private aiPanelTimer: number = -1;
  @State @Watch('syncOverlayAi') voiceRecording: boolean = false;
  @State voiceTranscribing: boolean = false;
  @State capsuleVoiceOpen: boolean = false;
  @State @Watch('syncOverlayCapsule') capsuleRecording: boolean = false;
  @State @Watch('syncOverlayCapsule') capsuleStage: 'idle' | 'recording' | 'transcribing' | 'saved' | 'error' = 'idle';
  @State @Watch('syncOverlayCapsule') capsuleSeconds: number = 0;
  @State @Watch('syncOverlayCapsule') capsuleTranscript: string = '';
  @State capsuleVoiceError: string = '';
  private chatScroller: Scroller = new Scroller();
  private aiFloatWindow: window.Window | undefined = undefined;
  private capsuleFloatWindow: window.Window | undefined = undefined;
  private aiFloatName: string = '';
  private capsuleFloatName: string = '';
  private aiFloatBusy: boolean = false;
  private capsuleFloatBusy: boolean = false;
  @StorageLink('ov_ai_send_tick') @Watch('onOverlayAiSend') ovAiSendTick: number = 0;
  @StorageLink('ov_ai_close_tick') @Watch('onOverlayAiClose') ovAiCloseTick: number = 0;
  @StorageLink('ov_ai_mic_tick') @Watch('onOverlayAiMic') ovAiMicTick: number = 0;
  @StorageLink('ov_cfg_save_tick') @Watch('onOverlayCfgSave') ovCfgSaveTick: number = 0;
  @StorageLink('ov_cap_rec_tick') @Watch('onOverlayCapRec') ovCapRecTick: number = 0;
  @StorageLink('ov_cap_close_tick') @Watch('onOverlayCapClose') ovCapCloseTick: number = 0;
  @StorageLink('ov_notes_changed_tick') @Watch('onOverlayNotesChanged') ovNotesChangedTick: number = 0;
  @StorageLink('ov_cfg_changed_tick') @Watch('onOverlayCfgChanged') ovCfgChangedTick: number = 0;
  @StorageLink('ov_bang_tick') @Watch('onOverlayBang') ovBangTick: number = 0;
  @State @Watch('syncOverlayNotes') notes: QuickNote[] = [];
  @State noteDraft: string = '';
  @State noteCategory: number = 0;
  @State hoverNoteId: number = -1;
  @State editingNoteId: number | undefined = undefined;
  @State noteFilter: 'active' | 'done' = 'active';
  @State bangOpen: boolean = false;
  @State bangWords: string[] = [];
  @State bangSource: string = '';
  @State screenWidth: number = 1280;
  @State screenHeight: number = 720;
  @State wallpaperIndex: number = AppStorage.get<number>('duo_wallpaper_index') ?? 0;
  @State wallpaper: string = DEFAULT_WALLPAPER;
  @State wallpaperOpen: boolean = false;
  @State controlOpen: boolean = false;
  @State oneStepOpen: boolean = false;
  @State dockMenuOpen: boolean = false;
  @State dockMenuX: number = 0;
  @State dockMenuY: number = 0;
  @State sysOpen: boolean = false;
  @State sysTab: 'task' | 'disk' | 'device' = 'task';
  @State sysTaskTab: 'process' | 'performance' = 'process';
  @State sysCpu: number = 0;
  @State sysMemTotalKb: number = 0;
  @State sysMemUsedKb: number = 0;
  @State sysProcs: SysProcess[] = [];
  @State sysDisks: SysDisk[] = [];
  @State sysDevices: SysDevice[] = [];
  @State sysSelectedPid: number = -1;
  @State sysStatus: string = '';
  @State sysMax: boolean = false;
  @State sysHover: boolean = false;
  @State sysDragging: boolean = false;
  @State sysWinX: number = 0;
  @State sysWinY: number = 0;
  @State smHover: boolean = false;
  @State smDragging: boolean = false;
  @State smWinX: number = 0;
  @State smWinY: number = 0;
  @State dockHoverKey: string = '';
  @State tileHoverKey: string = '';
  @State tilePressKey: string = '';
  @State cardHoverIndex: number = -1;
  private sysDragX0: number = 0;
  private sysDragY0: number = 0;
  private smDragX0: number = 0;
  private smDragY0: number = 0;
  @State smApp: string = 'none';
  @State smPage: string = 'root';
  @State smPhoneTab: string = 'dial';
  @State smDialNum: string = '';
  @State smStoreTab: string = 'recommend';
  @State smMax: boolean = false;
  @State fmEntries: DesktopFileEntry[] = [];
  @State fmSelected: string = 'root';
  @State fmLoaded: boolean = false;
  @State fmNote: string = '';
  @State fmQuery: string = '';
  @State fmView: string = 'grid';
  @State galTab: string = 'photos';
  @State hsDiscoveryOn: boolean = false;
  @State hsCode: string = '';
  @State hsStatus: string = '';
  @State hsPairedName: string = '';
  private hsListener: ((snapshot: CrossDeviceSnapshot) => void) | undefined = undefined;
  @State mmsThreads: SmMmsThread[] = [];
  @State mmsThread: number = -1;
  @State mmsDraft: string = '';
  @State mmsQuery: string = '';
  @State ctQuery: string = '';
  @State ctSel: string = '';
  @State smNotes2: SmNote[] = [];
  @State ntSel: number = -1;
  @State ntDraft: string = '';
  @State calcDisplay: string = '0';
  @State calcSmall: string = '';
  @State muTab: string = 'songs';
  @State muSong: number = 0;
  @State muPlaying: boolean = false;
  @State muProgress: number = 0;
  @State muScreen: boolean = false;
  @State clkTab: string = 'alarm';
  @State clkAlarms: SmAlarm[] = [];
  @State swRunning: boolean = false;
  @State swSec: number = 0;
  @State swLaps: number[] = [];
  @State tmRunning: boolean = false;
  @State tmRemain: number = 300;
  @State tmMinutes: number = 5;
  @State calOffset: number = 0;
  @State calSel: number = 0;
  @State recOn: boolean = false;
  @State recSec: number = 0;
  @State recList: SmRecording[] = [];
  @State mailSel: number = -1;
  @State brQuery: string = '';
  @State vidSel: number = 0;
  @State vidPlaying: boolean = false;
  @State vidProgress: number = 0;
  @State camMode: string = '拍照';
  @State camFlash: boolean = false;
  @State camPressed: boolean = false;
  private calcA: number = 0;
  private calcOp: string = '';
  private calcFresh: boolean = true;
  private calcMem: number = 0;
  @State sysCpuHistory: number[] = [];
  @State sysUptime: string = '';
  @State sysCpuKnown: boolean = false;
  @State sysRestricted: boolean = false;
  private sysTimer: number = -1;
  private ticksDelta: number = 0;
  private cpuLastTotal: number = 0;
  private cpuLastIdle: number = 0;
  private procTicks: Map<number, number> = new Map<number, number>();
  private mirrorTotalPrev: number = 0;
  @State aiCleanBusy: boolean = false;
  @State aiCleanStage: string = '';
  @State aiCleanReport: string = '';
  @State aiCleanFreed: number = 0;
  @State aiCleanBytes: number = 0;
  @State aiCleanPaths: string[] = [];
  private aiCleanCandidates: string[] = [];
  @State netAssistantOpen: boolean = false;
  @State netFaultIface: string = '';
  @State netAssistantStatus: string = '';
  @State netAssistantChecked: boolean = false;
  @State fileHits: FileHit[] = [];
  @State searchIndexReady: boolean = false;
  @State searchIndex: DesktopFileEntry[] = [];
  @State dynamicBoardOpen: boolean = false;
  private searchCache: Map<string, string> = new Map<string, string>();
  @State appMenuOpen: boolean = false;
  @State appMenuApp?: DesktopApp = undefined;
  @State appMenuX: number = 0;
  @State appMenuY: number = 0;
  @State netOn: boolean = true;
  @State btOn: boolean = true;
  @State airdropOn: boolean = false;
  @State muteOn: boolean = false;
  @State darkOn: boolean = false;
  @State airplaneOn: boolean = false;
  @State keepAwakeOn: boolean = false;
  @State eyeCareOn: boolean = false;
  @State blueFilterOn: boolean = false;
  @State vpnOn: boolean = false;
  @State hotspotOn: boolean = false;
  @State locationOn: boolean = true;
  @State subtitleOn: boolean = false;
  @State readModeOn: boolean = false;
  @State leftSwipeStartX: number = -1;
  @State leftSwipeActive: boolean = false;
  @State leftSwipeOffset: number = 0;
  private edgeMouseActive: boolean = false;
  @State windowHabit: string = 'windows';
  @State brightnessVal: number = 72;
  @State volumeVal: number = 58;
  @State batteryLevel: number = 100;
  @State batteryCharging: boolean = false;
  @State clock: string = '';
  @State date: string = '';
  @State loadError: string = '';
  @State toast: string = '';
  private padGestureStartX: number = 0;
  private padGestureStartY: number = 0;
  private padGestureFingers: number = 0;
  private padGestureActive: boolean = false;
  private padGestureUsed: boolean = false;
  private readonly wallpapers: string[] = [
    DEFAULT_WALLPAPER,
    'wp-01.jpg', 'wp-02.jpg', 'wp-03.jpg', 'wp-04.jpg', 'wp-05.jpg', 'wp-06.jpg',
    'wp-07.jpg', 'wp-08.jpg', 'wp-09.jpg', 'wp-10.jpg', 'wp-11.jpg', 'wp-12.jpg',
    'wp-13.jpg', 'wp-14.jpg', 'wp-15.jpg', 'wp-16.jpg', 'wp-17.jpg', 'wp-18.jpg',
    'wp-19.jpg', 'wp-20.jpg', 'wp-21.jpg', 'wp-22.jpg', 'wp-23.jpg', 'wp-24.jpg',
    'wp-25.jpg', 'wp-26.jpg', 'wp-27.jpg', 'wp-28.jpg', 'wp-29.jpg', 'wp-30.jpg',
    'wp-31.jpg', 'wp-32.jpg', 'wp-33.jpg', 'wp-34.jpg', 'wp-35.jpg', 'wp-36.jpg',
    'wp-37.jpg', 'wp-38.jpg', 'wp-39.jpg', 'wp-40.jpg', 'wp-41.jpg', 'wp-42.jpg',
    'wp-43.jpg', 'wp-44.jpg', 'wp-45.jpg', 'wp-46.jpg'
  ];
  private timer: number = -1;
  private toastTimer: number = -1;
  private noteStorePromise?: Promise<preferences.Preferences>;
  private aiStorePromise?: Promise<preferences.Preferences>;
  private wpStorePromise?: Promise<preferences.Preferences>;
  private ctrlStorePromise?: Promise<preferences.Preferences>;
  private batteryTick: number = 0;
  private aiRequest?: http.HttpRequest;
  private aiRequestId: number = 0;
  private audioRecorder?: media.AudioRecorder;
  private audioPlayer?: media.AudioPlayer;
  private notePlayer?: media.AudioPlayer;
  private notePlayingId: number = -1;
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
  private capsuleRecorder?: media.AudioRecorder;
  private capsulePath: string = '';
  private capsuleDraftPath: string = '';
  private capsuleTimer: number = -1;
  private capsuleRequestId: number = 0;
  private capsuleRequest?: http.HttpRequest;
  private destroyed: boolean = false;
  private crossDeviceListener?: (snapshot: CrossDeviceSnapshot) => void;
  private missionRequestId: number = 0;
  private overviewRequestId: number = 0;
  private phoneWindowSeq: number = 0;
  private talkTimer: number = -1;
  private talkActive: boolean = false;
  private oneStepTimer: number = -1;
  

  compact(): boolean {
    return this.screenWidth < 1000;
  }

  smWindowWidth(): string {
    if (this.smApp === 'files' && !this.compact()) {
      return `${this.px(900)}`;
    }
    return this.smMax ? '96%' : (this.compact() ? '92%' : `${this.px(432)}`);
  }

  smWindowHeight(): string {
    if (this.smApp === 'files' && !this.compact()) {
      return `${this.px(620)}`;
    }
    return this.smMax ? '94%' : (this.compact() ? '88%' : `${this.px(790)}`);
  }

  ui(): number {
    return Math.min(this.screenWidth / 1920, this.screenHeight / 1080);
  }

  px(v: number): number {
    return Math.round(v * this.ui());
  }

  labelSize(): number {
    return Math.max(this.px(TNT_FONT), 9);
  }

  appColumns(): number {
    return this.compact() ? 3 : 5;
  }

  appColumnsTemplate(): string {
    const cols: string[] = [];
    for (let i = 0; i < this.appColumns(); i++) {
      cols.push(`${this.px(TNT_CELL_W)}`);
    }
    return cols.join(' ');
  }

  appGridHeight(): number {
    return Math.max(128, Math.ceil(this.filteredApps().length / this.appColumns()) * this.px(TNT_CELL_H + 24) + 40);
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
    if (this.compact()) {
      return this.screenWidth - 18;
    }
    return 380;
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
    try {
      font.registerFont({ familyName: TNT_FONT_FAMILY, familySrc: $rawfile('SmartisanSans-Regular.otf') });
    } catch (err) {
    }
    this.wallpaperIndex = Math.max(0, Math.min(this.wallpapers.length - 1, this.wallpaperIndex));
    this.wallpaper = this.wallpapers[this.wallpaperIndex];
    this.syncSystemWallpaper(this.wallpaper);
    this.updateClock();
    this.timer = setInterval(() => this.updateClock(), 1000);
    const savedPins = AppStorage.get<string[]>('duo_desktop_pins');
    this.pins = (savedPins ? savedPins : DEFAULT_PINS)
      .filter((bundle: string) => bundle !== 'com.ohos.settings');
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
    this.noteStorePromise = this.openStore('duo_flash_capsules');
    this.aiStorePromise = this.openStore('duo_ai_settings');
    this.wpStorePromise = this.openStore('duo_wallpaper_settings');
    this.ctrlStorePromise = this.openStore('duo_control_settings');
    this.writeStateFile('r3_probe.txt', 'ok');
    hilog.info(0x0000, 'R3DBG', 'stateFile probe=%{public}s', this.stateFile('r3_probe.txt'));
    this.applyHabitFallback();
    this.applyWindowHabit();
    this.loadWallpaperStore();
    this.loadControlStore();
    this.refreshBattery();
    this.loadNoteStore();
    this.loadAiConfig();
    this.loadApps();
    setTimeout(() => {
      if (!this.destroyed) {
        try {
          this.seedDemoDocuments();
          this.buildSearchIndex();
        } catch (error) {
        }
      }
    }, 1200);
    this.crossDeviceListener = (snapshot: CrossDeviceSnapshot) => this.onCrossDeviceChange(snapshot);
    CrossDeviceService.addListener(this.crossDeviceListener);
    app.setImageRawDataCacheSize(20000000);
    app.setImageCacheCount(100);
  }

  aboutToDisappear(): void {
    this.destroyed = true;
    this.releaseNotePlayer();
    this.overviewRequestId++;
    this.releaseOverviewShots();
    if (this.timer >= 0) {
      clearInterval(this.timer);
      this.timer = -1;
    }
    if (this.toastTimer >= 0) {
      clearTimeout(this.toastTimer);
      this.toastTimer = -1;
    }
    if (this.sysTimer >= 0) {
      clearInterval(this.sysTimer);
      this.sysTimer = -1;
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
    this.capsuleRequestId++;
    if (this.capsuleTimer >= 0) {
      clearInterval(this.capsuleTimer);
      this.capsuleTimer = -1;
    }
    const capsuleRecorder = this.capsuleRecorder;
    this.capsuleRecorder = undefined;
    if (capsuleRecorder) {
      try {
        capsuleRecorder.stop();
      } catch (error) {
      }
      try {
        capsuleRecorder.release();
      } catch (error) {
      }
    }
    if (this.capsuleRequest) {
      this.capsuleRequest.destroy();
      this.capsuleRequest = undefined;
    }
  }

  private updateClock(): void {
    if (this.destroyed) {
      return;
    }
    const now = new Date();
    this.clock = `${this.pad(now.getHours())}:${this.pad(now.getMinutes())}`;
    const week = ['日', '一', '二', '三', '四', '五', '六'][now.getDay()];
    this.date = `${now.getMonth() + 1}月${now.getDate()}日 · 星期${week}`;
    this.batteryTick = (this.batteryTick + 1) % 15;
    if (this.batteryTick === 0) {
      this.refreshBattery();
    }
    if (this.swRunning) {
      this.swSec += 1;
    }
    if (this.tmRunning && this.tmRemain > 0) {
      this.tmRemain -= 1;
      if (this.tmRemain === 0) {
        this.tmRunning = false;
        this.notify('计时结束');
      }
    }
    if (this.muPlaying) {
      this.muProgress = (this.muProgress + 1) % 101;
    }
    if (this.recOn) {
      this.recSec += 1;
    }
    if (this.vidPlaying) {
      this.vidProgress = (this.vidProgress + 1) % 101;
    }
  }

  private refreshBattery(): void {
    try {
      this.batteryLevel = Math.max(0, Math.min(100, Math.round(batteryInfo.batterySOC)));
      this.batteryCharging = batteryInfo.chargingStatus === batteryInfo.BatteryChargeState.ENABLE ||
        batteryInfo.chargingStatus === batteryInfo.BatteryChargeState.FULL;
    } catch (error) {
    }
  }

  private async loadControlStore(): Promise<void> {
    try {
      const store = await this.ctrlStorePromise;
      if (!store || this.destroyed) {
        return;
      }
      const raw = await store.get('state', '');
      if (this.destroyed) {
        return;
      }
      const stateRaw = typeof raw === 'string' && raw.length > 0
        ? raw
        : this.readStateFile(CONTROL_STATE_FILE);
      if (stateRaw.length === 0) {
        return;
      }
      const saved = JSON.parse(stateRaw) as Record<string, number | string>;
      this.netOn = saved.netOn === 1;
      this.btOn = saved.btOn === 1;
      this.airdropOn = saved.airdropOn === 1;
      this.muteOn = saved.muteOn === 1;
      this.darkOn = saved.darkOn === 1;
      if (saved.windowHabit === 'mac' || saved.windowHabit === 'windows') {
        this.windowHabit = saved.windowHabit;
        this.applyWindowHabit();
      }
      this.brightnessVal = saved.brightness !== undefined ? Number(saved.brightness) : this.brightnessVal;
      this.volumeVal = saved.volume !== undefined ? Number(saved.volume) : this.volumeVal;
      this.applyWindowBrightness(this.brightnessVal);
    } catch (error) {
    }
  }

  private persistControl(): void {
    const state: Record<string, number | string> = {
      'netOn': this.netOn ? 1 : 0,
      'btOn': this.btOn ? 1 : 0,
      'airdropOn': this.airdropOn ? 1 : 0,
      'muteOn': this.muteOn ? 1 : 0,
      'darkOn': this.darkOn ? 1 : 0,
      'windowHabit': this.windowHabit,
      'brightness': this.brightnessVal,
      'volume': this.volumeVal
    };
    this.writeStateFile(CONTROL_STATE_FILE, JSON.stringify(state));
    this.ctrlStorePromise?.then(async (store: preferences.Preferences) => {
      try {
        await store.put('state', JSON.stringify(state));
        await store.flush();
      } catch (error) {
        hilog.error(0x0000, 'R3DBG', 'control preferences save failed: %{public}s',
          (error as BusinessError).message || 'unknown');
      }
    }).catch((error: BusinessError) => {
      hilog.error(0x0000, 'R3DBG', 'control store rejected: %{public}s',
        error.message || 'unknown');
    });
  }

  private applyWindowBrightness(value: number): void {
    try {
      window.getLastWindow(getContext(this)).then((win: window.Window) => {
        win.setWindowBrightness(Math.max(0.1, Math.min(1, value / 100))).catch(() => {
        });
      }).catch(() => {
      });
    } catch (error) {
    }
  }

  private applyWindowHabit(): void {
    try {
      systemParameter.setSync('persist.smartisan.window.buttons', this.windowHabit);
    } catch (error) {
    }
  }

  private setWindowHabit(habit: string): void {
    if (habit === this.windowHabit) {
      return;
    }
    this.windowHabit = habit;
    this.applyWindowHabit();
    this.persistControl();
    this.notify(habit === 'mac' ? '窗口习惯：Mac，红绿灯在左上角' : '窗口习惯：Windows，按钮在右上角');
  }

  private toggleDark(): void {
    this.darkOn = !this.darkOn;
    this.persistControl();
    this.notify(this.darkOn ? '深色模式已开启' : '深色模式已关闭');
  }

  private toggleControl(key: string): void {
    if (key === 'net') {
      this.netOn = !this.netOn;
      this.notify(this.netOn ? '网络已开启' : '网络已关闭');
    } else if (key === 'bt') {
      this.btOn = !this.btOn;
      this.notify(this.btOn ? '蓝牙已开启' : '蓝牙已关闭');
    } else if (key === 'airdrop') {
      this.airdropOn = !this.airdropOn;
      this.notify(this.airdropOn ? '隔空投送已开启，正在局域网内发现设备' : '隔空投送已关闭');
    } else if (key === 'mute') {
      this.muteOn = !this.muteOn;
      this.notify(this.muteOn ? '已静音' : '已取消静音');
    }
    this.persistControl();
  }

  private openControlPanel(): void {
    this.closeOverview();
    this.wallpaperOpen = false;
    this.searchOpen = false;
    this.notesOpen = false;
    this.bangOpen = false;
    this.selected = undefined;
    this.refreshBattery();
    animateTo({ duration: 220, curve: Curve.EaseOut }, () => {
      this.controlOpen = true;
    });
  }

  private toggleControlPanel(): void {
    if (this.controlOpen) {
      animateTo({ duration: 180, curve: Curve.EaseIn }, () => {
        this.controlOpen = false;
      });
      return;
    }
    this.openControlPanel();
  }

  private closeControlPanel(): void {
    if (!this.controlOpen) {
      return;
    }
    animateTo({ duration: 180, curve: Curve.EaseIn }, () => {
      this.controlOpen = false;
    });
  }

  // The dock's screenshot key captures the foreground task's real frame.
  // CAPTURE_SCREEN is not in the launcher signing profile, so system screen
  // capture is unavailable; MANAGE_MISSIONS snapshots are the honest path.
  private async captureScreen(): Promise<void> {
    try {
      const missions = await missionManager.getMissionInfos('', 8);
      const target = missions.find((mission) => mission.want.bundleName &&
        mission.want.bundleName !== 'com.ohos.launcher');
      if (target === undefined) {
        this.notify('没有可截取的应用窗口');
        return;
      }
      const snapshot = await missionManager.getMissionSnapShot('', target.missionId);
      const packer = image.createImagePacker();
      const options: image.PackingOption = { format: 'image/png', quality: 100 };
      const buffer = await packer.packing(snapshot.snapshot, options);
      const dir = `${getContext(this).filesDir}/screenshots`;
      try {
        fs.accessSync(dir);
      } catch (error) {
        fs.mkdirSync(dir);
      }
      const path = `${dir}/shot_${Date.now()}.png`;
      const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE);
      fs.writeSync(file.fd, buffer);
      fs.closeSync(file);
      packer.release();
      this.notify('截图已保存到应用沙箱 screenshots 目录');
    } catch (error) {
      hilog.error(0x0000, 'DuoDesktop', 'captureScreen failed code=%{public}d msg=%{public}s',
        (error as BusinessError).code || 0, (error as BusinessError).message || '');
      this.notify('截图失败：系统未授予屏幕捕获能力');
    }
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
      const nameIndex = new Map<string, number>();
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
        const app: DesktopApp = {
          key: key,
          bundleName: item.bundleName,
          abilityName: item.abilityName,
          moduleName: item.moduleName,
          name: item.name || item.bundleName.split('.').pop() || item.bundleName,
          system: item.system === true,
          iconId: item.iconId
        };
        const nameKey = app.name.trim().toLowerCase();
        const existingAt = nameIndex.get(nameKey);
        if (existingAt !== undefined) {
          const existing = loaded[existingAt];
          if (this.preferApp(app, existing)) {
            loaded[existingAt] = app;
          }
          continue;
        }
        nameIndex.set(nameKey, loaded.length);
        loaded.push(app);
      }
      const merged = this.collapsePhoneApps(loaded).sort((a, b) => a.name.localeCompare(b.name, 'zh-CN'));
      if (!merged.some((app: DesktopApp) => this.isStoreApp(app))) {
        merged.push({
          key: 'builtin:appstore',
          bundleName: 'com.revolution.appstore',
          abilityName: '',
          moduleName: '',
          name: '应用商店',
          system: true,
          iconId: 0
        });
      }
      if (!merged.some((app: DesktopApp) => this.isFileManagerApp(app))) {
        merged.push({
          key: 'builtin:filemanager',
          bundleName: 'com.revolution.filemanager',
          abilityName: '',
          moduleName: '',
          name: '文件管理',
          system: true,
          iconId: 0
        });
      }
      if (!merged.some((app: DesktopApp) => this.isHandShakerApp(app))) {
        merged.push({
          key: 'builtin:handshaker',
          bundleName: 'com.revolution.handshaker',
          abilityName: '',
          moduleName: '',
          name: 'HandShaker',
          system: true,
          iconId: 0
        });
      }
      this.ensureDefaultApps(merged);
      this.apps = merged;
      hilog.info(0x0000, 'DuoDesktop', 'EntryView apps=%{public}d width=%{public}d height=%{public}d cols=%{public}s',
        this.apps.length, this.screenWidth, this.screenHeight, this.appColumnsTemplate());
      this.loadIcons();
      this.refreshMissions();
    } catch (error) {
      if (!this.destroyed) {
        this.loadError = `应用列表加载失败：${(error as BusinessError).message || '未知错误'}`;
        hilog.error(0x0000, 'DuoDesktop', 'loadApps failed code=%{public}d msg=%{public}s',
          (error as BusinessError).code, (error as BusinessError).message);
      }
    }
  }

  private loadIcons(): void {
    for (const item of this.apps) {
      DesktopServices.loadIcon(item.iconId, item.bundleName, item.moduleName).then((image: string) => {
        if (!this.destroyed && image.startsWith('data:image')) {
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

  private openSmartisanSettings(page: string): void {
    this.smApp = 'settings';
    this.smPage = page;
    this.dockMenuOpen = false;
    this.refreshDisks();
  }

  private openSmartisanPhone(): void {
    this.smApp = 'phone';
    this.smPhoneTab = 'dial';
  }

  private openSmartisanStore(): void {
    this.smApp = 'store';
    this.smStoreTab = 'recommend';
  }

  private isStoreApp(item: DesktopApp): boolean {
    const bundle = item.bundleName.toLowerCase();
    const name = item.name.trim();
    return bundle.indexOf('appstore') >= 0 || bundle.indexOf('appcenter') >= 0 ||
      name === '应用商店' || name === '应用中心' || name === '商店';
  }

  private isFileManagerApp(item: DesktopApp): boolean {
    const bundle = item.bundleName.toLowerCase();
    return bundle.indexOf('filemanager') >= 0 || bundle.indexOf('fileman') >= 0 ||
      item.name.trim() === '文件管理' || item.name.trim() === '文件';
  }

  private isGalleryApp(item: DesktopApp): boolean {
    const bundle = item.bundleName.toLowerCase();
    const name = item.name.trim();
    return bundle.indexOf('gallery') >= 0 || bundle.indexOf('photo') >= 0 ||
      name === '图库' || name === '相册' || name === '照片';
  }

  private isHandShakerApp(item: DesktopApp): boolean {
    const bundle = item.bundleName.toLowerCase();
    return bundle.indexOf('handshaker') >= 0 || item.name.trim().toLowerCase() === 'handshaker';
  }

  private openSmartisanFiles(): void {
    this.smApp = 'files';
    this.fmSelected = 'root';
    this.fmQuery = '';
    this.refreshDisks();
    this.refreshSandboxFiles();
  }

  private openSmartisanGallery(): void {
    this.smApp = 'gallery';
    this.galTab = 'photos';
    this.refreshSandboxFiles();
  }

  private openSmartisanHandShaker(): void {
    this.smApp = 'handshaker';
    this.applyHandShaker(CrossDeviceService.getSnapshot());
    if (this.hsListener === undefined) {
      this.hsListener = (snapshot: CrossDeviceSnapshot) => this.applyHandShaker(snapshot);
      CrossDeviceService.addListener(this.hsListener);
    }
  }

  private applyHandShaker(snapshot: CrossDeviceSnapshot): void {
    this.hsPairedName = snapshot.paired ? snapshot.phoneName : '';
    this.hsDiscoveryOn = snapshot.discoveryEnabled;
    this.hsCode = snapshot.pairingCode || '';
    this.hsStatus = snapshot.status || '';
  }

  private ensureDefaultApps(list: DesktopApp[]): void {
    const builtins: DesktopApp[] = [
      { key: 'builtin:music', bundleName: 'com.revolution.music', abilityName: '', moduleName: '', name: '音乐', system: true, iconId: 0 },
      { key: 'builtin:calculator', bundleName: 'com.revolution.calculator', abilityName: '', moduleName: '', name: '计算器', system: true, iconId: 0 },
      { key: 'builtin:notes', bundleName: 'com.revolution.notes', abilityName: '', moduleName: '', name: '便签', system: true, iconId: 0 },
      { key: 'builtin:clock', bundleName: 'com.revolution.clock', abilityName: '', moduleName: '', name: '时钟', system: true, iconId: 0 },
      { key: 'builtin:weather', bundleName: 'com.revolution.weather', abilityName: '', moduleName: '', name: '天气', system: true, iconId: 0 },
      { key: 'builtin:calendar', bundleName: 'com.revolution.calendar', abilityName: '', moduleName: '', name: '日历', system: true, iconId: 0 },
      { key: 'builtin:recorder', bundleName: 'com.revolution.recorder', abilityName: '', moduleName: '', name: '录音机', system: true, iconId: 0 },
      { key: 'builtin:mail', bundleName: 'com.revolution.mail', abilityName: '', moduleName: '', name: '邮件', system: true, iconId: 0 },
      { key: 'builtin:browser', bundleName: 'com.revolution.browser', abilityName: '', moduleName: '', name: '浏览器', system: true, iconId: 0 },
      { key: 'builtin:video', bundleName: 'com.revolution.video', abilityName: '', moduleName: '', name: '视频', system: true, iconId: 0 }
    ];
    for (const builtin of builtins) {
      const kind = this.smExtraKind(builtin);
      if (!list.some((app: DesktopApp) => this.smExtraKind(app) === kind)) {
        list.push(builtin);
      }
    }
  }

  private smExtraKind(item: DesktopApp): string {
    const bundle = item.bundleName.toLowerCase();
    const name = item.name.trim();
    if (bundle.indexOf('mms') >= 0 || name === '信息' || name === '短信') {
      return 'mms';
    }
    if (bundle.indexOf('contact') >= 0 || name === '联系人' || name === '通讯录') {
      return 'contacts';
    }
    if (bundle.indexOf('note') >= 0 || name === '备忘录' || name === '便签' || name === '笔记') {
      return 'notes';
    }
    if (bundle.indexOf('camera') >= 0 || name === '相机') {
      return 'camera';
    }
    if (bundle.indexOf('music') >= 0 || name === '音乐') {
      return 'music';
    }
    if (bundle.indexOf('calc') >= 0 || name === '计算器') {
      return 'calculator';
    }
    if (bundle.indexOf('clock') >= 0 || name === '时钟' || name === '闹钟') {
      return 'clock';
    }
    if (bundle.indexOf('weather') >= 0 || name === '天气') {
      return 'weather';
    }
    if (bundle.indexOf('calendar') >= 0 || name === '日历') {
      return 'calendar';
    }
    if (bundle.indexOf('recorder') >= 0 || name === '录音机' || name === '录音') {
      return 'recorder';
    }
    if (bundle.indexOf('mail') >= 0 || bundle.indexOf('email') >= 0 || name === '邮件' || name === '邮箱') {
      return 'mail';
    }
    if (bundle.indexOf('browser') >= 0 || bundle.indexOf('nweb') >= 0 || name === '浏览器') {
      return 'browser';
    }
    if (bundle.indexOf('video') >= 0 || name === '视频' || name === '视频播放器') {
      return 'video';
    }
    return '';
  }

  private openSmartisanExtra(kind: string): void {
    this.selected = undefined;
    this.searchOpen = false;
    this.query = '';
    this.smPage = 'root';
    this.smApp = kind;
    if (kind === 'mms') {
      this.mmsThread = -1;
      this.mmsDraft = '';
      if (this.mmsThreads.length === 0) {
        this.mmsThreads = this.seedMms();
      }
    } else if (kind === 'contacts') {
      this.ctQuery = '';
      this.ctSel = '';
    } else if (kind === 'notes') {
      this.ntSel = -1;
      this.ntDraft = '';
      if (this.smNotes2.length === 0) {
        this.smNotes2 = this.seedNotes();
      }
    } else if (kind === 'music') {
      this.muTab = 'songs';
      this.muScreen = false;
    } else if (kind === 'clock') {
      this.clkTab = 'alarm';
      if (this.clkAlarms.length === 0) {
        this.clkAlarms = this.seedAlarms();
      }
    } else if (kind === 'calendar') {
      this.calOffset = 0;
      this.calSel = new Date().getDate();
    } else if (kind === 'recorder') {
      if (this.recList.length === 0) {
        this.recList = [
          { name: '会议记录', duration: '12:48', time: '今天 09:12' },
          { name: '语音备忘', duration: '00:36', time: '昨天 18:40' },
          { name: '课程录音', duration: '45:02', time: '11月28日 14:05' }
        ];
      }
    } else if (kind === 'mail') {
      this.mailSel = -1;
    } else if (kind === 'video') {
      this.vidSel = 0;
      this.vidPlaying = false;
      this.vidProgress = 0;
    } else if (kind === 'calculator') {
      this.calcDisplay = '0';
      this.calcSmall = '';
      this.calcA = 0;
      this.calcOp = '';
      this.calcFresh = true;
    } else if (kind === 'camera') {
      this.camMode = '拍照';
    }
  }

  private seedMms(): SmMmsThread[] {
    return [
      {
        id: 0, name: '李娜', snippet: '好的，我明天上午把合同带过去。', time: '10:42', unread: 2, tint: '#7BA7D9',
        msgs: [
          { out: false, text: '合同我看完了，条款没什么问题。', time: '10:38' },
          { out: true, text: '那明天见面签？', time: '10:40' },
          { out: false, text: '好的，我明天上午把合同带过去。', time: '10:42' }
        ]
      },
      {
        id: 1, name: '王鹏', snippet: '周末去爬山吗？天气预报说晴。', time: '昨天', unread: 0, tint: '#D9A06E',
        msgs: [
          { out: false, text: '周末去爬山吗？', time: '昨天 19:02' },
          { out: false, text: '天气预报说晴。', time: '昨天 19:03' },
          { out: true, text: '可以，几点出发？', time: '昨天 19:10' }
        ]
      },
      {
        id: 2, name: '10086', snippet: '您本月套餐流量已使用 80%。', time: '昨天', unread: 0, tint: '#9BC28E',
        msgs: [
          { out: false, text: '您本月套餐流量已使用 80%，回复 1 查询详情。', time: '昨天 08:00' }
        ]
      },
      {
        id: 3, name: '陈静', snippet: '设计稿更新了，链接发你邮箱了。', time: '11月30日', unread: 0, tint: '#C79BD9',
        msgs: [
          { out: false, text: '设计稿更新了，链接发你邮箱了。', time: '11月30日 16:20' },
          { out: true, text: '收到，我今晚看一下。', time: '11月30日 16:25' }
        ]
      }
    ];
  }

  private seedNotes(): SmNote[] {
    return [
      {
        id: 0, title: 'TNT 工作站清单', fav: true, time: '今天 08:20',
        body: '桌面：\n· 底部 Dock 12 个位置，保留一步与闪念胶囊\n· 应用抽屉按字母分组\n· 文件管理与 HandShaker 统一成锤子风格\n\n待办：\n1. 检查便签纸张纹理\n2. 对比 R1 的图标网格'
      },
      {
        id: 1, title: '周末采购', fav: false, time: '昨天 18:05',
        body: '牛奶、鸡蛋、咖啡豆\n水果：橙子、蓝莓\n顺带把台灯灯泡换掉。'
      },
      {
        id: 2, title: '想法：常驻闪念胶囊', fav: false, time: '11月29日 22:41',
        body: '把闪念胶囊固定在桌面右侧，按住说话，松开就形成一条便签。语音识别的结果先落到便签里，之后再慢慢整理。'
      },
      {
        id: 3, title: 'R1 界面笔记', fav: false, time: '11月27日 10:16',
        body: '锤子便签的纸张是浅木纹色，正文用深棕色而不是纯黑，时间戳更浅。列表里标题就是第一行文字。'
      }
    ];
  }

  private seedAlarms(): SmAlarm[] {
    return [
      { time: '07:30', label: '闹钟', repeat: '周一至周五', on: true },
      { time: '09:00', label: '晨会', repeat: '仅一次', on: false },
      { time: '12:30', label: '午休', repeat: '周六、周日', on: false }
    ];
  }

  private mmsVisible(): SmMmsThread[] {
    const query = this.mmsQuery.trim();
    if (query === '') {
      return this.mmsThreads;
    }
    return this.mmsThreads.filter((thread: SmMmsThread) =>
      thread.name.indexOf(query) >= 0 || thread.snippet.indexOf(query) >= 0);
  }

  private sendMms(): void {
    const text = this.mmsDraft.trim();
    if (text === '' || this.mmsThread < 0) {
      return;
    }
    const next: SmMmsThread[] = [];
    for (const thread of this.mmsThreads) {
      if (thread.id !== this.mmsThreads[this.mmsThread].id) {
        next.push(thread);
        continue;
      }
      const msgs: SmMmsMessage[] = thread.msgs.slice();
      msgs.push({ out: true, text, time: this.clock });
      next.push({
        id: thread.id, name: thread.name, snippet: text, time: this.clock,
        unread: 0, tint: thread.tint, msgs
      });
    }
    this.mmsThreads = next;
    this.mmsDraft = '';
  }

  private contactSections(): string[] {
    const seen: string[] = [];
    for (const contact of this.smContacts()) {
      if (!seen.includes(contact.section)) {
        seen.push(contact.section);
      }
    }
    return seen;
  }

  private smContacts(): SmContact[] {
    const all: SmContact[] = [
      { name: '陈静', phone: '138 0013 8000', mail: 'chenjing@example.com', section: 'C', tint: '#C79BD9' },
      { name: '李娜', phone: '139 1155 2200', mail: 'lina@example.com', section: 'L', tint: '#7BA7D9' },
      { name: '刘洋', phone: '136 8890 1122', mail: 'liuyang@example.com', section: 'L', tint: '#8FB9A8' },
      { name: '孙悦', phone: '135 6677 8899', mail: 'sunyue@example.com', section: 'S', tint: '#E0B36E' },
      { name: '王鹏', phone: '137 2211 3344', mail: 'wangpeng@example.com', section: 'W', tint: '#D9A06E' },
      { name: '吴敏', phone: '188 5566 7788', mail: 'wumin@example.com', section: 'W', tint: '#D98FA0' },
      { name: '张伟', phone: '133 4455 6677', mail: 'zhangwei@example.com', section: 'Z', tint: '#7FB2C9' },
      { name: '赵磊', phone: '150 8899 0011', mail: 'zhaolei@example.com', section: 'Z', tint: '#A7C97F' },
      { name: '郑浩', phone: '158 2233 4455', mail: 'zhenghao@example.com', section: 'Z', tint: '#C9B07F' },
      { name: '周杰', phone: '186 5566 0033', mail: 'zhoujie@example.com', section: 'Z', tint: '#9B9BD9' }
    ];
    const query = this.ctQuery.trim();
    return query === '' ? all : all.filter((contact: SmContact) =>
      contact.name.indexOf(query) >= 0 || contact.phone.indexOf(query) >= 0);
  }

  private wordFirst(text: string): string {
    const clean = text.replace(/[^0-9A-Za-z\u4e00-\u9fa5]/g, '');
    return clean.length > 0 ? clean.charAt(0) : '#';
  }

  private contactByName(name: string): SmContact | undefined {
    return this.smContacts().find((item: SmContact) => item.name === name);
  }

  private closeNoteEditor(): void {
    if (this.ntSel < 0) {
      return;
    }
    const draft = this.ntDraft;
    const next: SmNote[] = this.smNotes2.slice();
    const note = next[this.ntSel];
    if (note !== undefined) {
      const lines = draft.split('\n');
      next[this.ntSel] = {
        id: note.id,
        title: lines.length > 0 && lines[0].trim() !== '' ? lines[0].trim() : '无标题',
        body: draft,
        time: '刚刚',
        fav: note.fav
      };
      this.smNotes2 = next;
    }
    this.ntSel = -1;
    this.ntDraft = '';
  }

  private addNote(): void {
    const next: SmNote[] = this.smNotes2.slice();
    next.unshift({ id: Date.now(), title: '新建便签', body: '', time: '刚刚', fav: false });
    this.smNotes2 = next;
    this.ntSel = 0;
    this.ntDraft = '新建便签\n';
  }

  private openNote(index: number): void {
    const note = this.smNotes2[index];
    if (note === undefined) {
      return;
    }
    this.ntSel = index;
    this.ntDraft = note.body;
  }

  private calcNum(): number {
    const value = parseFloat(this.calcDisplay);
    return Number.isNaN(value) ? 0 : value;
  }

  private calcFormat(value: number): string {
    if (!Number.isFinite(value)) {
      return '错误';
    }
    const rounded = Number(value.toFixed(10));
    const text = rounded.toString();
    return text.length > 14 ? rounded.toExponential(6) : text;
  }

  private calcApply(a: number, b: number, op: string): number {
    if (op === '+') {
      return a + b;
    }
    if (op === '−') {
      return a - b;
    }
    if (op === '×') {
      return a * b;
    }
    if (op === '÷') {
      return b === 0 ? NaN : a / b;
    }
    return b;
  }

  private calcTap(label: string): void {
    if (/^[0-9]$/.test(label)) {
      if (this.calcFresh) {
        this.calcDisplay = label;
        this.calcFresh = false;
      } else if (this.calcDisplay.replace('-', '').replace('.', '').length < 12) {
        this.calcDisplay = this.calcDisplay === '0' ? label : this.calcDisplay + label;
      }
      return;
    }
    if (label === '.') {
      if (this.calcFresh) {
        this.calcDisplay = '0.';
        this.calcFresh = false;
      } else if (this.calcDisplay.indexOf('.') < 0) {
        this.calcDisplay += '.';
      }
      return;
    }
    if (label === '⌫') {
      if (this.calcFresh) {
        return;
      }
      const trimmed = this.calcDisplay.slice(0, this.calcDisplay.length - 1);
      this.calcDisplay = trimmed === '' || trimmed === '-' ? '0' : trimmed;
      this.calcFresh = this.calcDisplay === '0';
      return;
    }
    if (label === 'C') {
      this.calcDisplay = '0';
      this.calcSmall = '';
      this.calcA = 0;
      this.calcOp = '';
      this.calcFresh = true;
      return;
    }
    if (label === '±') {
      this.calcDisplay = this.calcDisplay.startsWith('-')
        ? this.calcDisplay.slice(1)
        : (this.calcDisplay === '0' ? '0' : '-' + this.calcDisplay);
      return;
    }
    if (label === '=') {
      if (this.calcOp !== '') {
        const result = this.calcApply(this.calcA, this.calcNum(), this.calcOp);
        this.calcSmall = `${this.calcFormat(this.calcA)} ${this.calcOp} ${this.calcFormat(this.calcNum())} =`;
        this.calcDisplay = this.calcFormat(result);
        this.calcOp = '';
        this.calcFresh = true;
      }
      return;
    }
    if (label === '÷' || label === '×' || label === '−' || label === '+') {
      if (this.calcOp !== '' && !this.calcFresh) {
        this.calcA = this.calcApply(this.calcA, this.calcNum(), this.calcOp);
      } else {
        this.calcA = this.calcNum();
      }
      this.calcOp = label;
      this.calcSmall = `${this.calcFormat(this.calcA)} ${label}`;
      this.calcDisplay = this.calcFormat(this.calcA);
      this.calcFresh = true;
      return;
    }
    if (label === 'MC') {
      this.calcMem = 0;
      this.calcSmall = '记忆已清除';
      return;
    }
    if (label === 'M+') {
      this.calcMem += this.calcNum();
      this.calcSmall = `M = ${this.calcFormat(this.calcMem)}`;
      this.calcFresh = true;
      return;
    }
    if (label === 'M−') {
      this.calcMem -= this.calcNum();
      this.calcSmall = `M = ${this.calcFormat(this.calcMem)}`;
      this.calcFresh = true;
      return;
    }
    if (label === 'MR') {
      this.calcDisplay = this.calcFormat(this.calcMem);
      this.calcSmall = 'M';
      this.calcFresh = false;
    }
  }

  private fileKind(name: string): string {
    const dot = name.lastIndexOf('.');
    const ext = dot >= 0 ? name.slice(dot + 1).toLowerCase() : '';
    if (/^(png|jpg|jpeg|webp|gif|bmp)$/.test(ext)) {
      return 'image';
    }
    if (/^(mp3|wav|m4a|flac|aac|ogg)$/.test(ext)) {
      return 'music';
    }
    if (/^(mp4|mkv|avi|mov|webm)$/.test(ext)) {
      return 'video';
    }
    if (/^(apk|hap|app)$/.test(ext)) {
      return 'install';
    }
    if (/^(zip|rar|7z|gz|tar)$/.test(ext)) {
      return 'compress';
    }
    if (/^(eml|msg)$/.test(ext)) {
      return 'mail';
    }
    return 'document';
  }

  private fmSize(size: number): string {
    if (size >= 1048576) {
      return `${(size / 1048576).toFixed(1)} MB`;
    }
    if (size >= 1024) {
      return `${Math.round(size / 1024)} KB`;
    }
    return `${size} B`;
  }

  private scanFiles(dir: string, list: DesktopFileEntry[], depth: number): void {
    try {
      const names = fs.listFileSync(dir);
      for (const name of names) {
        if (name.startsWith('.')) {
          continue;
        }
        const path = `${dir}/${name}`;
        let directory = false;
        let size = 0;
        try {
          const stat = fs.statSync(path);
          directory = stat.isDirectory();
          size = stat.size;
        } catch (error) {
          continue;
        }
        if (directory) {
          list.push({ name: name, size: 0, kind: 'folder', path: path });
          if (depth > 0) {
            this.scanFiles(path, list, depth - 1);
          }
        } else {
          list.push({ name: name, size: size, kind: this.fileKind(name), path: path });
        }
      }
    } catch (error) {
      this.fmNote = `无法读取沙盒目录：${(error as BusinessError).message || '未知错误'}`;
    }
  }

  private refreshSandboxFiles(): void {
    const list: DesktopFileEntry[] = [];
    this.fmNote = '';
    this.scanFiles(getContext(this).filesDir, list, 1);
    this.fmEntries = list;
    this.fmLoaded = true;
  }

  private writeTextFile(path: string, text: string): void {
    const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
    fs.writeSync(file.fd, text);
    fs.closeSync(file);
  }

  private seedDemoDocuments(): void {
    const dir = getContext(this).filesDir;
    const documents: string[][] = [
      ['供应商清单-草编包.md',
        '# 草编包供应商清单（2026-11 第四周）\n\n' +
        '| 供应商 | 地区 | 单价 | 交期 | 备注 |\n' +
        '| --- | --- | --- | --- | --- |\n' +
        '| 青禾藤编 | 青岛 | 42 元 | 15 天 | 草编包主供，支持定制提手 |\n' +
        '| 南岭工艺品 | 南宁 | 38 元 | 21 天 | 拉菲草材质，起订 500 件 |\n' +
        '| 海盐草编社 | 嘉兴 | 45 元 | 12 天 | 打样快，质检严格 |\n\n' +
        '结论：草编包本季优先青禾藤编，备选海盐草编社。\n'],
      ['科研周报-2026-11-28.md',
        '# 科研周报\n\n本周完成 TNT 桌面多任务管理器原型：任务快照平铺、窗口切换与结束任务。\n' +
        '下周计划：接入实时 CPU / 内存采样，联调语义搜索的文件索引。\n'],
      ['草编包采购备注.txt',
        '草编包供应商比价记录：青禾 42 元、南岭 38 元、海盐 45 元。\n' +
        '上周寄出的三个草编包样品已回收，手感以海盐草编社最细腻。\n'],
      ['会议纪要-桌面改版.txt',
        '桌面改版例会纪要：底栏保持 64 px；搜索框支持文件名与文件内容检索。\n' +
        'AI 动态分栏需展示最近文件、闪念胶囊与常用应用。\n']
    ];
    for (const doc of documents) {
      const path = `${dir}/${doc[0]}`;
      try {
        if (!fs.accessSync(path)) {
          this.writeTextFile(path, doc[1]);
        }
      } catch (error) {
      }
    }
    const cacheRoot = `${getContext(this).cacheDir}/preview`;
    try {
      if (!fs.accessSync(cacheRoot)) {
        fs.mkdirSync(cacheRoot, true);
      }
      for (let i = 0; i < 6; i++) {
        const path = `${cacheRoot}/render-cache-${i}.tmp`;
        if (!fs.accessSync(path)) {
          this.writeTextFile(path, `preview-cache ${i} `.repeat(4096));
        }
      }
    } catch (error) {
    }
  }

  private buildSearchIndex(): void {
    if (this.searchIndexReady) {
      return;
    }
    const list: DesktopFileEntry[] = [];
    try {
      const root = getContext(this).filesDir;
      if (fs.accessSync(root)) {
        this.scanSearchFiles(root, list, 4);
      }
    } catch (error) {
    }
    this.searchIndex = list.slice(0, 800);
    this.searchCache.clear();
    this.searchIndexReady = true;
  }

  private scanSearchFiles(dir: string, list: DesktopFileEntry[], depth: number): void {
    if (list.length >= 800 || depth < 0) {
      return;
    }
    let names: string[] = [];
    try {
      names = fs.listFileSync(dir);
    } catch (error) {
      return;
    }
    for (const name of names) {
      if (list.length >= 800) {
        return;
      }
      if (name.startsWith('.')) {
        continue;
      }
      const path = `${dir}/${name}`;
      let directory = false;
      let size = 0;
      let mtime = 0;
      try {
        const stat = fs.statSync(path);
        directory = stat.isDirectory();
        size = stat.size;
        mtime = stat.mtime;
      } catch (error) {
        continue;
      }
      if (directory) {
        this.scanSearchFiles(path, list, depth - 1);
      } else {
        list.push({ name: name, size: size, kind: this.fileKind(name), path: path, mtime: mtime });
      }
    }
  }

  private textPreview(path: string): string {
    const cached = this.searchCache.get(path);
    if (cached !== undefined) {
      return cached;
    }
    const dot = path.lastIndexOf('.');
    const ext = dot >= 0 ? path.substring(dot + 1).toLowerCase() : '';
    const textual = ext === 'txt' || ext === 'md' || ext === 'json' || ext === 'csv' ||
      ext === 'log' || ext === 'ini' || ext === 'yaml' || ext === 'xml' || ext === 'html';
    if (!textual) {
      this.searchCache.set(path, '');
      return '';
    }
    let text = '';
    try {
      if (fs.statSync(path).size <= 160 * 1024) {
        text = fs.readTextSync(path);
      }
    } catch (error) {
      text = '';
    }
    this.searchCache.set(path, text);
    return text;
  }

  private searchFileHits(): FileHit[] {
    const keyword = this.query.trim().toLocaleLowerCase();
    if (keyword.length === 0) {
      return [];
    }
    const hits: FileHit[] = [];
    for (const entry of this.searchIndex) {
      if (entry.path === undefined) {
        continue;
      }
      if (entry.name.toLocaleLowerCase().includes(keyword)) {
        hits.push({
          name: entry.name, path: entry.path, kind: entry.kind,
          snippet: '文件名匹配', size: entry.size
        });
      } else {
        const text = this.textPreview(entry.path);
        if (text.length === 0) {
          continue;
        }
        const index = text.toLocaleLowerCase().indexOf(keyword);
        if (index < 0) {
          continue;
        }
        const start = Math.max(0, index - 18);
        const snippet = text.substring(start, Math.min(text.length, index + keyword.length + 26))
          .replace(/\s+/g, ' ').trim();
        hits.push({ name: entry.name, path: entry.path, kind: entry.kind, snippet: snippet, size: entry.size });
      }
      if (hits.length >= 14) {
        break;
      }
    }
    return hits;
  }

  private dynamicNotes(): QuickNote[] {
    return this.notes.filter((note) => note.done !== true).slice(0, 3);
  }

  private dynamicFiles(): DesktopFileEntry[] {
    const files = this.searchIndex.filter((entry) =>
      entry.kind !== 'folder' && entry.path !== undefined && entry.mtime !== undefined);
    files.sort((a: DesktopFileEntry, b: DesktopFileEntry) => (b.mtime ?? 0) - (a.mtime ?? 0));
    return files.slice(0, 4);
  }

  private frequentApps(): DesktopApp[] {
    const result: DesktopApp[] = [];
    for (const entry of this.recentEntries()) {
      if (!result.some((app: DesktopApp) => app.key === entry.app.key)) {
        result.push(entry.app);
      }
      if (result.length === 3) {
        return result;
      }
    }
    for (const app of this.pinnedApps()) {
      if (!result.some((item: DesktopApp) => item.key === app.key)) {
        result.push(app);
      }
      if (result.length === 3) {
        return result;
      }
    }
    for (const app of this.apps) {
      if (!result.some((item: DesktopApp) => item.key === app.key)) {
        result.push(app);
      }
      if (result.length === 3) {
        break;
      }
    }
    return result;
  }

  private openFileHit(hit: FileHit): void {
    this.searchOpen = false;
    this.smApp = 'files';
    this.fmSelected = 'root';
    this.refreshSandboxFiles();
    if (!this.fmEntries.some((entry: DesktopFileEntry) => entry.path === hit.path)) {
      this.fmEntries = this.fmEntries.concat([
        { name: hit.name, size: hit.size, kind: hit.kind, path: hit.path }
      ]);
    }
    this.fmQuery = hit.name;
  }

  private collectCacheCandidates(): DesktopFileEntry[] {
    const context = getContext(this);
    const roots: string[] = [
      `${context.cacheDir}/preview`,
      `${context.filesDir}/cache`,
      `${context.filesDir}/temp`
    ];
    const items: DesktopFileEntry[] = [];
    for (const root of roots) {
      this.walkCacheFiles(root, items, 3);
    }
    return items;
  }

  private walkCacheFiles(dir: string, items: DesktopFileEntry[], depth: number): void {
    if (depth < 0 || items.length >= 400) {
      return;
    }
    let names: string[] = [];
    try {
      names = fs.listFileSync(dir);
    } catch (error) {
      return;
    }
    for (const name of names) {
      if (items.length >= 400) {
        return;
      }
      const path = `${dir}/${name}`;
      let directory = false;
      let size = 0;
      try {
        const stat = fs.statSync(path);
        directory = stat.isDirectory();
        size = stat.size;
      } catch (error) {
        continue;
      }
      if (directory) {
        this.walkCacheFiles(path, items, depth - 1);
      } else if (size > 0) {
        items.push({ name: name, size: size, kind: this.fileKind(name), path: path });
      }
    }
  }

  private async startAiDiskClean(): Promise<void> {
    if (this.aiCleanBusy) {
      return;
    }
    this.aiCleanBusy = true;
    this.aiCleanFreed = 0;
    this.aiCleanBytes = 0;
    this.aiCleanReport = '';
    this.aiCleanPaths = [];
    this.aiCleanStage = '正在扫描缓存目录…';
    const items = this.collectCacheCandidates();
    if (items.length === 0) {
      this.aiCleanBusy = false;
      this.aiCleanStage = '';
      this.aiCleanReport = '没有发现可清理的缓存文件';
      return;
    }
    const total = items.reduce((sum: number, item: DesktopFileEntry) => sum + item.size, 0);
    this.aiCleanCandidates = items.map((item: DesktopFileEntry) => item.path || '');
    this.aiCleanStage = `发现 ${items.length} 个缓存文件（${this.fmSize(total)}），正在分析…`;
    if (this.aiConfig.apiKey.length === 0) {
      this.aiCleanPaths = this.aiCleanCandidates.slice();
      this.aiCleanBytes = total;
      this.aiCleanBlockDone(items.length, total,
        '本地分析：以上均为应用缓存与预览残片，可安全删除。未配置云端 AI，已使用本地规则。');
      return;
    }
    await this.requestAiDiskAnalysis(items, total);
  }

  private aiCleanBlockDone(count: number, total: number, report: string): void {
    this.aiCleanBusy = false;
    this.aiCleanStage = '';
    this.aiCleanReport = report;
  }

  private async requestAiDiskAnalysis(items: DesktopFileEntry[], total: number): Promise<void> {
    const listing = items.slice(0, 30)
      .map((item: DesktopFileEntry) => `${item.path} | ${this.fmSize(item.size)}`)
      .join('\n');
    const plan: AiChatPayload = {
      model: this.aiConfig.model,
      stream: false,
      messages: [
        {
          role: 'system',
          content: '你是磁盘清理助手。用户给出应用缓存目录中的文件列表。' +
            '这些文件都在缓存目录内，可安全删除。请只回复 JSON：' +
            '{"delete":["完整路径"],"summary":"一句中文结论"}，不要输出其他文字。'
        },
        { role: 'user', content: listing }
      ]
    };
    const messages = JSON.stringify(plan);
    const request = http.createHttp();
    try {
      const response = await request.request(`${this.aiRoot()}/chat/completions`, {
        method: http.RequestMethod.POST,
        header: {
          'Content-Type': 'application/json',
          'Authorization': `Bearer ${this.aiConfig.apiKey}`
        },
        extraData: messages,
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 12000,
        readTimeout: 30000
      });
      if (response.responseCode < 200 || response.responseCode >= 300) {
        throw new Error(`HTTP ${response.responseCode}`);
      }
      const raw = typeof response.result === 'string' ? response.result : JSON.stringify(response.result);
      const chunk = JSON.parse(raw) as AiStreamChunk;
      const content = chunk.choices?.[0]?.message?.content || '';
      const jsonStart = content.indexOf('{');
      const jsonEnd = content.lastIndexOf('}');
      if (jsonStart < 0 || jsonEnd <= jsonStart) {
        throw new Error('无法解析 AI 返回');
      }
      const parsed = JSON.parse(content.substring(jsonStart, jsonEnd + 1)) as AiCleanPlan;
      const chosen = (parsed.delete || []).filter((path: string) => this.aiCleanCandidates.includes(path));
      const paths = chosen.length > 0 ? chosen : this.aiCleanCandidates.slice();
      const bytes = this.aiCleanCandidates.reduce((sum: number, path: string, index: number) =>
        chosen.includes(path) || chosen.length === 0 ? sum + (items[index]?.size || 0) : sum, 0);
      this.aiCleanPaths = paths;
      this.aiCleanBytes = bytes;
      this.aiCleanBlockDone(items.length, bytes,
        (parsed.summary && parsed.summary.length > 0 ? parsed.summary : `AI 判定 ${paths.length} 个文件可删除`) +
        `（共 ${this.fmSize(bytes)}）`);
    } catch (error) {
      this.aiCleanPaths = this.aiCleanCandidates.slice();
      this.aiCleanBytes = total;
      this.aiCleanBlockDone(items.length, total,
        `云端 AI 暂不可用，已改用本地规则：${items.length} 个缓存文件均可删除（${this.fmSize(total)}）。`);
    } finally {
      request.destroy();
    }
  }

  private runAiDiskClean(): void {
    if (this.aiCleanPaths.length === 0) {
      return;
    }
    let freeBefore = 0;
    try {
      freeBefore = statvfs.getFreeSizeSync('/data');
    } catch (error) {
    }
    let removed = 0;
    let failed = 0;
    for (const path of this.aiCleanPaths) {
      try {
        fs.unlinkSync(path);
        removed++;
      } catch (error) {
        failed++;
      }
    }
    let freeAfter = freeBefore;
    try {
      freeAfter = statvfs.getFreeSizeSync('/data');
    } catch (error) {
    }
    this.aiCleanFreed = Math.max(0, freeAfter - freeBefore);
    this.aiCleanReport = `已释放可用空间：清理 ${removed} 个缓存文件` +
      (failed > 0 ? `，${failed} 个被系统占用` : '') + '。';
    this.aiCleanPaths = [];
    this.aiCleanCandidates = [];
    this.aiCleanBytes = 0;
    this.aiCleanStage = '';
    this.refreshDisks();
    this.searchCache.clear();
    this.searchIndexReady = false;
    this.buildSearchIndex();
  }

  private fmCategoryLabel(kind: string): string {
    if (kind.indexOf('s-') === 0) {
      return this.fmCategoryLabel(kind.substring(2));
    }
    if (kind === 'root') {
      return '全部文件';
    }
    if (kind === 'recent') {
      return '最近使用';
    }
    if (kind === 'desktop') {
      return '桌面';
    }
    if (kind === 'storage') {
      return '手机存储';
    }
    if (kind === 'download') {
      return '下载';
    }
    if (kind === 'image') {
      return '图片';
    }
    if (kind === 'music') {
      return '音乐';
    }
    if (kind === 'video') {
      return '视频';
    }
    if (kind === 'document') {
      return '文档';
    }
    if (kind === 'unzip') {
      return '解压文件';
    }
    if (kind === 'install') {
      return '应用程序';
    }
    if (kind === 'compress') {
      return '压缩包';
    }
    if (kind === 'favorite') {
      return '收藏文件';
    }
    if (kind === 'trash') {
      return '回收站';
    }
    if (kind === 'mail') {
      return '邮件附件';
    }
    return '文件管理';
  }

  private fmVisible(): DesktopFileEntry[] {
    if (this.fmSelected === 'root' || this.fmSelected === 'recent' || this.fmSelected === 'storage') {
      return this.fmEntries;
    }
    if (this.fmSelected === 'download') {
      return this.fmEntries.filter((e) => e.name.toLowerCase().indexOf('download') >= 0);
    }
    const kind = this.fmSelected.indexOf('s-') === 0 ? this.fmSelected.substring(2) : this.fmSelected;
    return this.fmEntries.filter((e) => e.kind === kind);
  }

  private fmFiltered(): DesktopFileEntry[] {
    const keyword = this.fmQuery.trim().toLowerCase();
    if (keyword === '') {
      return this.fmVisible();
    }
    return this.fmVisible().filter((e) => e.name.toLowerCase().indexOf(keyword) >= 0);
  }

  private fmKindCount(kind: string): number {
    if (kind === 'root' || kind === 'recent') {
      return this.fmEntries.length;
    }
    return this.fmEntries.filter((e) => e.kind === kind).length;
  }

  private fmEntryIconFile(entry: DesktopFileEntry): string {
    if (entry.kind === 'folder') {
      return 'sm-fm-folder.png';
    }
    const dot = entry.name.lastIndexOf('.');
    const ext = dot >= 0 ? entry.name.substring(dot + 1).toLowerCase() : '';
    if (ext === 'doc' || ext === 'docx' || ext === 'docm') {
      return 'sm-fm-docx.png';
    }
    if (ext === 'xls' || ext === 'xlsx' || ext === 'xlsm') {
      return 'sm-fm-xlsx.png';
    }
    if (ext === 'ppt' || ext === 'pptx' || ext === 'pptm') {
      return 'sm-fm-pptx.png';
    }
    if (ext === 'pdf') {
      return 'sm-fm-pdf.png';
    }
    if (ext === 'txt') {
      return 'sm-fm-txt.png';
    }
    if (ext === 'zip') {
      return 'sm-fm-zip.png';
    }
    if (ext === 'rar' || ext === '7z') {
      return 'sm-fm-rar.png';
    }
    if (ext === 'apk' || ext === 'hap') {
      return 'sm-fm-apk.png';
    }
    if (this.fileKind(entry.name) === 'document') {
      return 'sm-fm-doc-default.png';
    }
    return this.categoryIconFile(entry.kind);
  }

  private categoryIconFile(kind: string): string {
    if (kind === 'image') {
      return 'sm-fm-image.png';
    }
    if (kind === 'music') {
      return 'sm-fm-music.png';
    }
    if (kind === 'video') {
      return 'sm-fm-video.png';
    }
    if (kind === 'install') {
      return 'sm-fm-install.png';
    }
    if (kind === 'compress') {
      return 'sm-fm-compress.png';
    }
    if (kind === 'mail') {
      return 'sm-fm-mail.png';
    }
    if (kind === 'folder') {
      return 'sm-fm-folder.png';
    }
    return 'sm-fm-doc-default.png';
  }

  private galImages(): DesktopFileEntry[] {
    return this.fmEntries.filter((e) => e.kind === 'image' && e.path !== undefined);
  }

  private closeSmartisan(): void {
    this.smApp = 'none';
    this.smPage = 'root';
    this.fmSelected = 'root';
  }

  private async launch(item: DesktopApp): Promise<void> {
    hilog.info(0x0000, 'DuoDesktop', 'launch name=%{public}s bundle=%{public}s', item.name, item.bundleName);
    this.closeOverview();
    this.smWinX = 0;
    this.smWinY = 0;
    this.smDragging = false;
    this.smHover = false;
    if (item.bundleName === 'com.ohos.settings') {
      this.selected = undefined;
      this.searchOpen = false;
      this.query = '';
      this.tab = 'workspace';
      this.openSmartisanSettings('root');
      return;
    }
    if (item.bundleName === 'com.ohos.callui' || this.isPhoneApp(item)) {
      this.selected = undefined;
      this.searchOpen = false;
      this.query = '';
      this.tab = 'workspace';
      this.openSmartisanPhone();
      return;
    }
    if (this.isStoreApp(item)) {
      this.selected = undefined;
      this.searchOpen = false;
      this.query = '';
      this.tab = 'workspace';
      this.openSmartisanStore();
      return;
    }
    if (this.isFileManagerApp(item)) {
      this.selected = undefined;
      this.searchOpen = false;
      this.query = '';
      this.tab = 'workspace';
      this.openSmartisanFiles();
      return;
    }
    if (this.isGalleryApp(item)) {
      this.selected = undefined;
      this.searchOpen = false;
      this.query = '';
      this.tab = 'workspace';
      this.openSmartisanGallery();
      return;
    }
    if (this.isHandShakerApp(item)) {
      this.selected = undefined;
      this.searchOpen = false;
      this.query = '';
      this.tab = 'workspace';
      this.openSmartisanHandShaker();
      return;
    }
    const extraKind = this.smExtraKind(item);
    if (extraKind !== '') {
      this.tab = 'workspace';
      this.selected = undefined;
      this.searchOpen = false;
      this.query = '';
      this.openSmartisanExtra(extraKind);
      return;
    }
    this.selected = undefined;
    this.searchOpen = false;
    this.notesOpen = false;
    this.query = '';
    try {
      await DesktopServices.launch(
        item.bundleName,
        item.abilityName,
        item.moduleName,
        this.compact() ? undefined : this.phoneWindowBounds()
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

  // TNT 2.0 runs phone apps as portrait freeform windows that sit side by side
  // and can be stretched by the window manager; cascade each new window.
  private phoneWindowBounds(): FloatingWindowBounds {
    const sw = vp2px(this.screenWidth);
    const sh = vp2px(this.screenHeight);
    const marginX = Math.max(Math.round(sw * 0.03), 24);
    const height = Math.round(sh * 0.82);
    const width = Math.round(height * 9 / 19.5);
    const gap = 16;
    const perRow = Math.max(1, Math.floor((sw - marginX * 2 + gap) / (width + gap)));
    const slot = this.phoneWindowSeq % perRow;
    const row = Math.floor(this.phoneWindowSeq / perRow);
    this.phoneWindowSeq++;
    const baseTop = Math.round(sh * 0.06);
    return {
      left: marginX + slot * (width + gap),
      top: Math.min(baseTop + (row % 4) * 24, Math.max(sh - height - 24, baseTop)),
      width: width,
      height: height
    };
  }

  // TNT's One Step keeps the dock bar at the top of the screen.
  private dockAtTop(): boolean {
    return this.oneStepOpen;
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

  private releaseOverviewShots(): void {
    for (const shot of this.overviewShots) {
      if (shot.pixel !== undefined) {
        try {
          shot.pixel.release();
        } catch (error) {
        }
      }
    }
    this.overviewShots = [];
  }

  private toggleOverview(): void {
    if (this.overviewOpen) {
      this.closeOverview();
      return;
    }
    this.openOverview();
  }

  private openOverview(): void {
    this.searchOpen = false;
    this.notesOpen = false;
    this.wallpaperOpen = false;
    this.controlOpen = false;
    this.bangOpen = false;
    this.dismissLegacyAiPanel();
    this.selected = undefined;
    this.query = '';
    if (this.tab !== 'workspace') {
      this.tab = 'workspace';
    }
    this.releaseOverviewShots();
    this.overviewLoading = true;
    animateTo({ duration: 220, curve: Curve.EaseOut }, () => {
      this.overviewOpen = true;
    });
    this.loadOverviewShots();
  }

  private closeOverview(): void {
    if (!this.overviewOpen) {
      return;
    }
    this.overviewRequestId++;
    animateTo({ duration: 220, curve: Curve.EaseIn }, () => {
      this.overviewOpen = false;
    });
    setTimeout(() => {
      if (!this.destroyed && !this.overviewOpen) {
        this.releaseOverviewShots();
      }
    }, 260);
  }

  private async loadOverviewShots(): Promise<void> {
    const requestId = ++this.overviewRequestId;
    try {
      const missions = await missionManager.getMissionInfos('', 16);
      if (this.destroyed || requestId !== this.overviewRequestId || !this.overviewOpen) {
        return;
      }
      const sorted = missions.slice().sort((a, b) => {
        const left = Date.parse(b.timestamp);
        const right = Date.parse(a.timestamp);
        return (Number.isFinite(left) ? left : 0) - (Number.isFinite(right) ? right : 0);
      });
      const pending: OverviewShot[] = [];
      for (const mission of sorted) {
        const bundleName = mission.want.bundleName || '';
        if (bundleName.length === 0 || bundleName === 'com.ohos.launcher') {
          continue;
        }
        const item = this.apps.find((appItem) => appItem.bundleName === bundleName);
        const label = (mission.label || '').trim();
        pending.push({
          missionId: mission.missionId,
          bundleName: bundleName,
          label: label.length > 0 ? label : (item !== undefined ? item.name : bundleName),
          ratio: 1.6,
          closable: mission.lockedState !== true && mission.unclearable !== true
        });
        if (pending.length === 9) {
          break;
        }
      }
      this.overviewLoading = true;
      if (pending.length === 0) {
        this.overviewLoading = false;
      }
      for (const shot of pending) {
        let pixel: image.PixelMap | undefined = undefined;
        let ratio = shot.ratio;
        try {
          const snap = await missionManager.getMissionSnapShot('', shot.missionId);
          if (this.destroyed || requestId !== this.overviewRequestId || !this.overviewOpen) {
            if (snap.snapshot !== undefined) {
              snap.snapshot.release();
            }
            return;
          }
          pixel = snap.snapshot;
          try {
            await pixel.flip(false, true);
          } catch (error) {
          }
          if (this.destroyed || requestId !== this.overviewRequestId || !this.overviewOpen) {
            try {
              pixel.release();
            } catch (error) {
            }
            return;
          }
          try {
            const info = await snap.snapshot.getImageInfo();
            const width = info.size.width;
            const height = info.size.height;
            if (width > 0 && height > 0) {
              ratio = width / height;
            }
          } catch (error) {
          }
        } catch (error) {
        }
        const next = this.overviewShots.slice();
        next.push({
          missionId: shot.missionId,
          bundleName: shot.bundleName,
          label: shot.label,
          ratio: Math.min(2.0, Math.max(0.62, ratio)),
          pixel: pixel,
          closable: shot.closable
        });
        this.overviewShots = next;
        this.overviewLoading = false;
      }
    } catch (error) {
      if (this.destroyed || requestId !== this.overviewRequestId) {
        return;
      }
      this.overviewLoading = false;
      this.notify(`无法读取任务快照：${(error as BusinessError).message || '未知错误'}`);
    }
  }

  private async focusOverviewMission(missionId: number): Promise<void> {
    this.closeOverview();
    try {
      await missionManager.moveMissionToFront(missionId);
    } catch (error) {
      this.notify('无法切换到该任务');
    }
  }

  private async dismissOverviewMission(missionId: number): Promise<void> {
    const target = this.overviewShots.find((shot) => shot.missionId === missionId);
    if (target === undefined) {
      return;
    }
    if (!target.closable) {
      this.notify('该任务受保护，无法结束');
      return;
    }
    const kept: OverviewShot[] = this.overviewShots.filter((shot) => shot.missionId !== missionId);
    animateTo({ duration: 260, curve: Curve.EaseOut }, () => {
      this.overviewShots = kept;
    });
    this.missionRequestId++;
    if (kept.length === 0) {
      this.overviewLoading = false;
    }
    let failure = '';
    try {
      await missionManager.clearMission(missionId);
    } catch (error) {
      failure = (error as BusinessError).message || '系统拒绝';
    }
    if (this.destroyed) {
      if (target.pixel !== undefined) {
        try {
          target.pixel.release();
        } catch (error) {
        }
      }
      return;
    }
    if (failure.length > 0) {
      if (!this.overviewOpen) {
        if (target.pixel !== undefined) {
          try {
            target.pixel.release();
          } catch (error) {
          }
        }
        return;
      }
      this.overviewShots = this.overviewShots.concat([target]);
      this.notify(`无法结束该任务：${failure}`);
      return;
    }
    if (target.pixel !== undefined) {
      try {
        target.pixel.release();
      } catch (error) {
      }
    }
  }

  private overviewApp(shot: OverviewShot): DesktopApp | undefined {
    return this.apps.find((item) => item.bundleName === shot.bundleName);
  }

  private overviewTileHeight(): number {
    return this.px(this.compact() ? 196 : 306);
  }

  private overviewTileWidth(shot: OverviewShot): number {
    const height = this.overviewTileHeight();
    const width = Math.round(height * Math.min(2.0, Math.max(0.62, shot.ratio)));
    const maxWidth = this.px(this.compact() ? 280 : 540);
    const minWidth = this.px(140);
    return Math.max(minWidth, Math.min(maxWidth, width));
  }

  private async resumeTask(entry: DesktopRecent): Promise<void> {
    this.selected = undefined;
    this.searchOpen = false;
    this.notesOpen = false;
    this.query = '';
    if (entry.app.bundleName === 'com.ohos.settings') {
      this.openSmartisanSettings('root');
      return;
    }
    if (entry.app.bundleName === 'com.ohos.callui' || this.isPhoneApp(entry.app)) {
      this.openSmartisanPhone();
      return;
    }
    if (this.isStoreApp(entry.app)) {
      this.openSmartisanStore();
      return;
    }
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
    this.closeOverview();
    this.tab = 'apps';
    this.searchOpen = false;
    this.notesOpen = false;
    this.query = '';
    this.drawerBoard = 0;
  }

  private openWorkspace(): void {
    this.closeOverview();
    this.tab = 'workspace';
    this.searchOpen = false;
    this.notesOpen = false;
    this.dismissLegacyAiPanel();
    this.query = '';
  }

  private openSearch(): void {
    this.closeOverview();
    this.searchOpen = true;
    this.notesOpen = false;
    this.dismissLegacyAiPanel();
    this.wallpaperOpen = false;
    this.tab = 'workspace';
    this.query = '';
    this.dynamicBoardOpen = true;
  }

  private openNotes(): void {
    this.notesOpen = true;
    this.searchOpen = false;
    this.dismissLegacyAiPanel();
    this.wallpaperOpen = false;
    const editing = this.notes.find((note) => note.id === this.editingNoteId);
    this.noteFilter = editing?.done === true ? 'done' : 'active';
  }

  private openCrossDevice(): void {
    this.crossDeviceOpen = true;
    this.searchOpen = false;
    this.notesOpen = false;
    this.dismissLegacyAiPanel();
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
    this.aiPanelMounted = false;
    this.searchOpen = false;
    this.notesOpen = false;
    this.wallpaperOpen = false;
    this.aiError = '';
    this.aiPanelOffset = 0;
    this.aiPanelHiddenX = 9999;
    if (this.aiPanelTimer >= 0) {
      clearTimeout(this.aiPanelTimer);
    }
    this.showAiFloat();
  }

  private openAiPanelLegacy(): void {
    this.aiOpen = true;
    this.aiPanelMounted = true;
    this.aiError = '';
    this.aiPanelOffset = 0;
    this.aiPanelHiddenX = 9999;
    if (this.aiPanelTimer >= 0) {
      clearTimeout(this.aiPanelTimer);
    }
    this.loadAiConfig().then(() => {
      if (!this.destroyed && this.aiOpen && this.aiConfig.contextEnabled) {
        this.refreshAiContextPreview();
      }
    });
  }

  private async showAiFloat(): Promise<void> {
    await this.loadAiConfig();
    this.syncOverlayConfig();
    this.syncOverlayAi();
    const win = await this.ensureFloatWindow('ai');
    if (win === undefined) {
      if (!this.destroyed) {
        this.openAiPanelLegacy();
      }
      return;
    }
    this.aiOpen = true;
    try {
      await win.showWindow();
    } catch (error) {
      hilog.warn(0x0000, 'R3DBG', 'ai float show failed: %{public}s',
        (error as BusinessError).message || 'unknown');
    }
    if (!this.destroyed && this.aiConfig.contextEnabled) {
      this.refreshAiContextPreview();
    }
  }

  private async showCapsuleFloat(): Promise<boolean> {
    this.syncOverlayCapsule();
    this.syncOverlayNotes();
    const win = await this.ensureFloatWindow('capsule');
    if (win === undefined) {
      return false;
    }
    try {
      await win.showWindow();
    } catch (error) {
      hilog.warn(0x0000, 'R3DBG', 'capsule float show failed: %{public}s',
        (error as BusinessError).message || 'unknown');
    }
    return true;
  }

  private async ensureFloatWindow(mode: string): Promise<window.Window | undefined> {
    const existing = mode === 'capsule' ? this.capsuleFloatWindow : this.aiFloatWindow;
    if (existing !== undefined) {
      if (this.floatWindowAlive(mode)) {
        return existing;
      }
      if (mode === 'capsule') {
        this.capsuleFloatWindow = undefined;
        this.capsuleFloatName = '';
      } else {
        this.aiFloatWindow = undefined;
        this.aiFloatName = '';
      }
    }
    if (mode === 'capsule' ? this.capsuleFloatBusy : this.aiFloatBusy) {
      return undefined;
    }
    if (mode === 'capsule') {
      this.capsuleFloatBusy = true;
    } else {
      this.aiFloatBusy = true;
    }
    try {
      const win = await this.createFloatWindow(mode);
      if (win !== undefined) {
        if (mode === 'capsule') {
          this.capsuleFloatWindow = win;
        } else {
          this.aiFloatWindow = win;
        }
      }
      return win;
    } finally {
      if (mode === 'capsule') {
        this.capsuleFloatBusy = false;
      } else {
        this.aiFloatBusy = false;
      }
    }
  }

  // The float closes itself when the desktop page is not processing ticks, so
  // a held window handle can already be dead when the dock button is pressed.
  private floatWindowAlive(mode: string): boolean {
    const name = mode === 'capsule' ? this.capsuleFloatName : this.aiFloatName;
    if (name.length === 0) {
      return false;
    }
    try {
      return window.findWindow(name) !== undefined;
    } catch (error) {
      return false;
    }
  }

  private floatWidth(mode: string): number {
    return mode === 'capsule' ? 360 : 400;
  }

  private floatHeight(mode: string): number {
    if (mode === 'capsule') {
      return Math.min(620, this.screenHeight - 96);
    }
    return this.screenHeight - 96;
  }

  private floatX(mode: string, width: number): number {
    let right = this.screenWidth - 16;
    if (mode === 'capsule' && this.aiFloatWindow !== undefined) {
      right -= this.floatWidth('ai') + 16;
    }
    return Math.max(12, right - width);
  }

  private winLift(dragging: boolean, hovered: boolean): number {
    return dragging ? 18 : (hovered ? 6 : 0);
  }

  private winClampX(x: number): number {
    const limit = Math.max(80, this.screenWidth / 2 - 140);
    return Math.max(-limit, Math.min(limit, x));
  }

  private winClampY(y: number): number {
    const limit = Math.max(60, this.screenHeight / 2 - 100);
    return Math.max(-limit, Math.min(limit, y));
  }

  private async createFloatWindow(mode: string): Promise<window.Window | undefined> {
    const width = this.floatWidth(mode);
    const height = this.floatHeight(mode);
    const candidates: window.WindowType[] = [window.WindowType.TYPE_FLOAT, window.WindowType.TYPE_DIALOG];
    const context = getContext(this) as common.UIAbilityContext;
    AppStorage.setOrCreate<string>('ov_mode', mode);
    for (let i = 0; i < candidates.length; i++) {
      const type = candidates[i];
      const name = `${mode === 'capsule' ? 'r3_capsule' : 'r3_ai'}_${Date.now()}`;
      try {
        const win = await window.createWindow({
          name: name,
          windowType: type,
          ctx: context
        });
        try {
          win.setWindowDecorVisible(false);
        } catch (decorError) {
        }
        try {
          win.setWindowBackgroundColor('#00000000');
        } catch (bgError) {
        }
        AppStorage.setOrCreate<string>('ov_window_mode', mode);
        AppStorage.setOrCreate<string>('ov_window_name', name);
        AppStorage.setOrCreate<string>('ov_backdrop_wall', this.wallpaper);
        AppStorage.setOrCreate<number>('ov_backdrop_sw', this.screenWidth);
        AppStorage.setOrCreate<number>('ov_backdrop_sh', this.screenHeight);
        AppStorage.setOrCreate<number>('ov_backdrop_x', this.floatX(mode, width));
        AppStorage.setOrCreate<number>('ov_backdrop_y', 20);
        await win.loadContent('pages/FloatPanels');
        try {
          await win.resize(vp2px(width), vp2px(height));
          await win.moveWindowTo(vp2px(this.floatX(mode, width)), vp2px(20));
        } catch (layoutError) {
          hilog.warn(0x0000, 'R3DBG', 'float window layout skipped: %{public}s',
            (layoutError as BusinessError).message || 'unknown');
        }
        await win.showWindow();
        try {
          win.setWindowBackgroundColor('#00000000');
        } catch (bgError) {
          hilog.warn(0x0000, 'R3DBG', 'float window bg clear failed: %{public}s',
            (bgError as BusinessError).message || 'unknown');
        }
        if (mode === 'capsule') {
          this.capsuleFloatName = name;
        } else {
          this.aiFloatName = name;
        }
        hilog.info(0x0000, 'R3DBG', 'float window %{public}s created with type %{public}d',
          mode, type);
        return win;
      } catch (error) {
        hilog.error(0x0000, 'R3DBG', 'float window %{public}s type %{public}d failed: %{public}s',
          mode, type, (error as BusinessError).message || 'unknown');
      }
    }
    return undefined;
  }

  private hideAiFloat(): void {
    const win = this.aiFloatWindow;
    this.aiFloatWindow = undefined;
    this.aiFloatName = '';
    this.aiOpen = false;
    this.aiPanelMounted = false;
    this.stopAiRequest();
    this.stopVoiceRecording(false);
    this.releaseAudioPlayer();
    if (win !== undefined) {
      win.destroyWindow().catch(() => undefined);
    }
  }

  private hideCapsuleFloat(): void {
    const win = this.capsuleFloatWindow;
    this.capsuleFloatWindow = undefined;
    this.capsuleFloatName = '';
    if (win !== undefined) {
      win.destroyWindow().catch(() => undefined);
    }
  }

  // Launcher side panels only displace the legacy in-page AI panel; the float
  // window deliberately outlives them so it can stay open over other tasks.
  private dismissLegacyAiPanel(): void {
    if (this.aiFloatWindow === undefined) {
      this.aiOpen = false;
      this.aiPanelMounted = false;
    }
  }

  private syncOverlayConfig(): void {
    AppStorage.setOrCreate<string>('ov_cfg_base', this.aiConfig.baseUrl);
    AppStorage.setOrCreate<string>('ov_cfg_key', this.aiConfig.apiKey);
    AppStorage.setOrCreate<string>('ov_cfg_model', this.aiConfig.model);
    AppStorage.setOrCreate<string>('ov_cfg_prompt', this.aiConfig.systemPrompt);
    AppStorage.setOrCreate<boolean>('ov_cfg_stream', this.aiConfig.stream);
    AppStorage.setOrCreate<boolean>('ov_cfg_context', this.aiConfig.contextEnabled);
    AppStorage.setOrCreate<boolean>('ov_ai_ready', this.aiConfig.apiKey.trim().length > 0);
  }

  private syncOverlayAi(): void {
    AppStorage.setOrCreate<AiMessage[]>('ov_ai_messages', this.aiMessages.slice(-60));
    AppStorage.setOrCreate<boolean>('ov_ai_busy', this.aiBusy);
    AppStorage.setOrCreate<string>('ov_ai_error', this.aiError);
    AppStorage.setOrCreate<boolean>('ov_ai_voice', this.voiceRecording);
    AppStorage.setOrCreate<boolean>('ov_ai_ready', this.aiConfig.apiKey.trim().length > 0);
  }

  private syncOverlayCapsule(): void {
    AppStorage.setOrCreate<boolean>('ov_recording', this.capsuleRecording);
    AppStorage.setOrCreate<string>('ov_stage', this.capsuleStage);
    AppStorage.setOrCreate<number>('ov_seconds', this.capsuleSeconds);
    AppStorage.setOrCreate<string>('ov_transcript', this.capsuleTranscript);
  }

  private syncOverlayNotes(): void {
    const overlay: OverlayNote[] = [];
    for (const note of this.notes) {
      overlay.push({
        id: note.id,
        text: note.text,
        time: note.createdAt,
        done: note.done === true,
        important: note.important === true,
        category: note.category ?? 0,
        audio: note.audio ?? ''
      });
    }
    AppStorage.setOrCreate<OverlayNote[]>('ov_notes', overlay);
  }

  private onOverlayAiSend(): void {
    const payload = AppStorage.get<string>('ov_ai_payload') ?? '';
    if (payload.trim().length === 0) {
      return;
    }
    AppStorage.setOrCreate<string>('ov_ai_payload', '');
    this.sendAiMessage(payload);
  }

  private onOverlayAiClose(): void {
    this.closeAi();
  }

  private onOverlayAiMic(): void {
    this.toggleVoiceRecording();
  }

  private onOverlayCfgSave(): void {
    this.aiConfig.baseUrl = AppStorage.get<string>('ov_cfg_base') ?? this.aiConfig.baseUrl;
    this.aiConfig.apiKey = AppStorage.get<string>('ov_cfg_key') ?? this.aiConfig.apiKey;
    this.aiConfig.model = AppStorage.get<string>('ov_cfg_model') ?? this.aiConfig.model;
    this.aiConfig.systemPrompt = AppStorage.get<string>('ov_cfg_prompt') ?? this.aiConfig.systemPrompt;
    this.aiConfig.stream = AppStorage.get<boolean>('ov_cfg_stream') ?? this.aiConfig.stream;
    this.aiConfig.contextEnabled = AppStorage.get<boolean>('ov_cfg_context') ?? this.aiConfig.contextEnabled;
    this.saveAiConfig().then(() => {
      if (this.destroyed) {
        return;
      }
      this.syncOverlayConfig();
      this.syncOverlayAi();
    });
  }

  private onOverlayCapRec(): void {
    if (this.capsuleRecording) {
      this.stopCapsuleRecording();
      return;
    }
    if (this.capsuleStage !== 'transcribing') {
      this.startCapsuleRecording();
    }
  }

  private onOverlayCapClose(): void {
    if (this.capsuleRecording) {
      this.stopCapsuleRecording();
    }
    if (this.capsuleTimer >= 0) {
      clearInterval(this.capsuleTimer);
      this.capsuleTimer = -1;
    }
    this.hideCapsuleFloat();
    if (AppStorage.get<boolean>('ov_notes_pending') === true) {
      AppStorage.setOrCreate<boolean>('ov_notes_pending', false);
      this.openNotes();
    }
  }

  private onOverlayNotesChanged(): void {
    this.mergeNotesFromStore();
  }

  private onOverlayBang(): void {
    const text = AppStorage.get<string>('ov_bang_text') ?? '';
    AppStorage.setOrCreate<string>('ov_bang_text', '');
    if (text.trim().length > 0) {
      this.openBigBang(text);
    }
  }

  private onOverlayCfgChanged(): void {
    this.loadAiConfig().then(() => {
      if (!this.destroyed) {
        this.syncOverlayConfig();
        this.syncOverlayAi();
      }
    });
  }

  // Capsules recorded from the float window land in the shared store; merge
  // only ids the desktop does not know yet so unsaved local edits survive.
  private async mergeNotesFromStore(): Promise<void> {
    try {
      const store = await this.noteStorePromise;
      if (!store || this.destroyed) {
        return;
      }
      const storedCount = await store.get('capsule_count', 0);
      const count = typeof storedCount === 'number' && Number.isInteger(storedCount)
        ? Math.max(0, Math.min(storedCount, 100))
        : 0;
      const stored: QuickNote[] = [];
      for (let index = 0; index < count; index++) {
        const note = this.parseStoredNote(await store.get(`capsule_${index}`, ''));
        if (note) {
          stored.push(note);
        }
      }
      const known = new Set<number>();
      for (const note of stored) {
        known.add(note.id);
      }
      const merged: QuickNote[] = [];
      for (const note of stored) {
        merged.push(note);
      }
      for (const note of this.notes) {
        if (!known.has(note.id)) {
          merged.push(this.copyNote(note));
        }
      }
      merged.sort((left, right) => right.id - left.id);
      this.noteCount = count;
      if (!this.destroyed) {
        this.notes = merged.slice(0, 100);
        AppStorage.setOrCreate('duo_quick_notes', this.notes);
      }
    } catch (error) {
      hilog.warn(0x0000, 'R3DBG', 'merge overlay notes failed: %{public}s',
        (error as BusinessError).message || 'unknown');
    }
  }

  private aiPanelX(): number {
    if (this.aiPanelOffset >= this.aiPanelHiddenX - 1) {
      return this.aiPanelHiddenX;
    }
    return this.screenWidth - this.px(this.aiPanelWidth()) + this.px(this.aiPanelOffset);
  }

  // TNT One Step is not a mode: the top landing dock exists only while content
  // is being dragged (file, text or a flash capsule) and folds away on release.
  private summonOneStep(): void {
    if (this.oneStepTimer >= 0) {
      clearTimeout(this.oneStepTimer);
      this.oneStepTimer = -1;
    }
    if (!this.oneStepOpen) {
      animateTo({ duration: 200, curve: Curve.EaseOut }, () => {
        this.oneStepOpen = true;
      });
    }
    this.oneStepTimer = setTimeout(() => {
      this.oneStepTimer = -1;
      if (!this.destroyed) {
        this.closeOneStep();
      }
    }, 15000);
  }

  private closeOneStep(): void {
    if (this.oneStepTimer >= 0) {
      clearTimeout(this.oneStepTimer);
      this.oneStepTimer = -1;
    }
    if (!this.oneStepOpen) {
      return;
    }
    animateTo({ duration: 180, curve: Curve.EaseIn }, () => {
      this.oneStepOpen = false;
    });
  }

  private showTaskManager(): void {
    this.showTaskView();
  }

  private showTaskView(): void {
    this.closeOverview();
    this.tab = 'tasks';
    this.searchOpen = false;
    this.notesOpen = false;
    this.aiOpen = false;
    this.selected = undefined;
    this.query = '';
    this.refreshMissions();
  }

  private onDockMouse(event: MouseEvent): void {
    if (event.button !== MouseButton.Right || event.action !== MouseAction.Press) {
      return;
    }
    this.openDockMenuAt(event.windowX, event.windowY);
  }

  private onDockLongPress(event: GestureEvent): void {
    const fingers = event.fingerList;
    if (fingers !== undefined && fingers.length > 0) {
      this.openDockMenuAt(fingers[0].globalX, fingers[0].globalY);
    }
  }

  private openDockMenuAt(x: number, y: number): void {
    const menuWidth = 222;
    const menuHeight = 132;
    const targetX = Math.min(Math.max(8, x - menuWidth / 2),
      Math.max(8, this.screenWidth - menuWidth - 8));
    const rawY = this.dockAtTop() ? y + 6 : y - menuHeight - 6;
    this.dockMenuX = targetX;
    this.dockMenuY = Math.max(8, Math.min(rawY, this.screenHeight - menuHeight - 8));
    this.controlOpen = false;
    this.dockMenuOpen = true;
  }

  private openAppMenuAt(item: DesktopApp, x: number, y: number): void {
    const menuWidth = 220;
    const menuHeight = 172;
    const targetX = Math.min(Math.max(8, x - menuWidth / 2),
      Math.max(8, this.screenWidth - menuWidth - 8));
    const targetY = Math.min(Math.max(8, y - menuHeight / 2),
      Math.max(8, this.screenHeight - menuHeight - 8));
    this.appMenuApp = item;
    this.appMenuX = targetX;
    this.appMenuY = targetY;
    this.appMenuOpen = true;
    this.dockMenuOpen = false;
    this.controlOpen = false;
    this.selected = undefined;
  }

  private togglePinApp(item: DesktopApp): void {
    this.appMenuOpen = false;
    if (this.pins.includes(item.bundleName)) {
      this.pins = this.pins.filter((bundle: string) => bundle !== item.bundleName);
      this.notify(`已取消固定：${item.name}`);
    } else {
      this.pins = this.pins.concat([item.bundleName]);
      this.notify(`已固定到侧边栏：${item.name}`);
    }
    AppStorage.setOrCreate('duo_desktop_pins', this.pins);
  }

  private async uninstallAppFromMenu(item: DesktopApp): Promise<void> {
    this.appMenuOpen = false;
    if (item.system) {
      this.notify('系统应用受保护，无法卸载');
      return;
    }
    try {
      const bundleInstaller = await installer.getBundleInstaller();
      await bundleInstaller.uninstall(item.bundleName);
      if (this.destroyed) {
        return;
      }
      this.notify(`${item.name} 已卸载`);
      this.loadApps();
    } catch (error) {
      this.notify(`卸载未完成：${(error as BusinessError).message || '系统未授予卸载权限'}`);
    }
  }

  private openInTntWindow(item: DesktopApp): void {
    this.appMenuOpen = false;
    this.notify(`${item.name} 以 TNT 窗口方式启动`);
    void this.launch(item);
  }

  private openDockFiles(): void {
    this.closeOverview();
    const bundles: string[] = [
      'com.smartisanos.filemanager', 'com.ohos.filemanager', 'com.ohos.files',
      'com.ohos.fileman', 'com.ohos.filemanagement'
    ];
    let target: DesktopApp | undefined = undefined;
    for (const bundle of bundles) {
      target = this.apps.find((item: DesktopApp) => item.bundleName === bundle);
      if (target !== undefined) {
        break;
      }
    }
    if (target === undefined) {
      target = this.apps.find((item: DesktopApp) => /文件|file/i.test(`${item.name} ${item.bundleName}`));
    }
    if (target === undefined) {
      this.openSmartisanFiles();
      return;
    }
    this.launch(target);
  }

  private openSysTool(tab: 'task' | 'disk' | 'device'): void {
    this.dockMenuOpen = false;
    this.controlOpen = false;
    this.sysOpen = true;
    this.sysTab = tab;
    this.sysWinX = 0;
    this.sysWinY = 0;
    this.sysDragging = false;
    this.sysHover = false;
    this.sysTaskTab = 'process';
    this.sysSelectedPid = -1;
    this.sysStatus = '';
    this.cpuLastTotal = 0;
    this.cpuLastIdle = 0;
    this.ticksDelta = 0;
    this.sysCpuKnown = false;
    this.sysRestricted = false;
    this.procTicks = new Map<number, number>();
    this.mirrorTotalPrev = 0;
    this.writeStateFile('sys_probe.txt', this.sysProbeReport());
    this.sampleCpu();
    this.sampleMem();
    if (tab === 'disk') {
      this.refreshDisks();
    } else if (tab === 'device') {
      this.refreshDevices();
    } else {
      this.sampleProcesses();
    }
    if (this.sysTimer >= 0) {
      clearInterval(this.sysTimer);
    }
    this.sysTimer = setInterval(() => {
      if (!this.sysOpen || this.sysTab !== 'task') {
        return;
      }
      this.sampleCpu();
      this.sampleMem();
      this.sampleProcesses();
    }, 2000);
  }

  private closeSysTools(): void {
    this.sysOpen = false;
    this.sysSelectedPid = -1;
    if (this.sysTimer >= 0) {
      clearInterval(this.sysTimer);
      this.sysTimer = -1;
    }
  }

  private readTextSafe(path: string): string {
    try {
      if (!fs.accessSync(path)) {
        return '';
      }
      return fs.readTextSync(path);
    } catch (error) {
      return '';
    }
  }

  private sysParam(key: string): string {
    try {
      const value: string = systemParameter.getSync(key, '');
      return typeof value === 'string' ? value : '';
    } catch (error) {
      return '';
    }
  }

  private sysVersionText(): string {
    const version = this.sysParam('const.product.software.version').trim();
    if (version.length === 0) {
      return 'OpenHarmony 4.1';
    }
    return version.toLowerCase().startsWith('openharmony') ? version : `OpenHarmony ${version}`;
  }

  private cpuCountFallback(): string {
    const online = this.readTextSafe('/sys/devices/system/cpu/online').trim();
    if (online.length === 0) {
      return '—';
    }
    let count = 0;
    for (const part of online.split(',')) {
      const bounds = part.split('-');
      const low = parseInt(bounds[0], 10);
      const high = bounds.length > 1 ? parseInt(bounds[1], 10) : low;
      if (!Number.isNaN(low) && !Number.isNaN(high)) {
        count += high - low + 1;
      }
    }
    return count > 0 ? `${count}` : '—';
  }

  private liveMirrorLine(prefix: string): string {
    const mirror = this.readTextSafe(`${getContext(this).filesDir}/proc_live.txt`);
    if (mirror.length === 0) {
      return '';
    }
    for (const line of mirror.split('\n')) {
      if (line.startsWith(prefix)) {
        return line.substring(prefix.length).trim();
      }
    }
    return '';
  }

  private sampleCpu(): void {
    let raw = this.readTextSafe('/proc/stat');
    if (raw.length === 0) {
      raw = this.liveMirrorLine('CPU ');
    }
    if (raw.length === 0) {
      return;
    }
    const line = raw.split('\n')[0];
    const parts = line.trim().split(/\s+/);
    if (parts.length < 5 || parts[0] !== 'cpu') {
      return;
    }
    let total = 0;
    for (let i = 1; i < parts.length && i <= 8; i++) {
      const value = parseInt(parts[i], 10);
      if (!Number.isNaN(value)) {
        total += value;
      }
    }
    const idle = parseInt(parts[4], 10) + (parts[5] !== undefined ? parseInt(parts[5], 10) : 0);
    if (this.cpuLastTotal > 0) {
      const delta = total - this.cpuLastTotal;
      const idleDelta = idle - this.cpuLastIdle;
      if (delta > 0) {
        this.ticksDelta = delta;
        this.sysCpu = Math.max(0, Math.min(100, Math.round((delta - idleDelta) / delta * 100)));
        this.sysCpuKnown = true;
        const history = this.sysCpuHistory.slice();
        history.push(this.sysCpu);
        this.sysCpuHistory = history.length > 36 ? history.slice(history.length - 36) : history;
      }
    }
    this.cpuLastTotal = total;
    this.cpuLastIdle = idle;
  }

  private sampleMem(): void {
    const raw = this.readTextSafe('/proc/meminfo');
    if (raw.length > 0) {
      let total = 0;
      let available = 0;
      for (const line of raw.split('\n')) {
        if (line.startsWith('MemTotal:')) {
          total = parseInt(line.replace(/[^0-9]/g, ''), 10);
        } else if (line.startsWith('MemAvailable:')) {
          available = parseInt(line.replace(/[^0-9]/g, ''), 10);
        }
      }
      if (total > 0) {
        this.sysMemTotalKb = total;
        this.sysMemUsedKb = Math.max(0, total - available);
      }
    } else {
      const mirror = this.liveMirrorLine('MEM ').split(/\s+/);
      const total = parseInt(mirror[0] ?? '', 10);
      const available = parseInt(mirror[1] ?? '', 10);
      if (!Number.isNaN(total) && total > 0) {
        this.sysMemTotalKb = total;
        this.sysMemUsedKb = Math.max(0, total - (Number.isNaN(available) ? 0 : available));
      }
    }
    let uptime = this.readTextSafe('/proc/uptime').trim().split(/\s+/);
    if (uptime.length > 0 && !Number.isNaN(parseFloat(uptime[0]))) {
      this.sysUptime = this.fmtUptime(parseFloat(uptime[0]));
    } else {
      const mirrorUp = this.liveMirrorLine('UP ');
      if (mirrorUp.length > 0 && !Number.isNaN(parseFloat(mirrorUp))) {
        this.sysUptime = this.fmtUptime(parseFloat(mirrorUp));
      } else {
        this.sysUptime = this.readSystemUptime();
      }
    }
  }

  private readSystemUptime(): string {
    try {
      const ms = systemDateTime.getUptime(systemDateTime.TimeType.STARTUP);
      if (typeof ms === 'number' && ms > 0) {
        return this.fmtUptime(ms / 1000);
      }
    } catch (error) {
    }
    try {
      return this.fmtUptime(process.uptime());
    } catch (error) {
      return this.sysUptime;
    }
  }

  private procStateLabel(state: number): string {
    if (state === appManager.ProcessState.STATE_FOREGROUND) {
      return '前台';
    } else if (state === appManager.ProcessState.STATE_ACTIVE) {
      return '活跃';
    } else if (state === appManager.ProcessState.STATE_BACKGROUND) {
      return '后台';
    } else if (state === appManager.ProcessState.STATE_CREATE) {
      return '启动中';
    }
    return '—';
  }

  private sampleProcesses(): void {
    void this.sampleProcessesAsync();
  }

  private async sampleProcessesAsync(): Promise<void> {
    const procs: SysProcess[] = [];
    const ticks: Map<number, number> = new Map<number, number>();
    let usedApi = false;
    try {
      const infos = await appManager.getRunningProcessInformation();
      for (const info of infos) {
        const appNames = info.bundleNames ?? [];
        const name = appNames.length > 0
          ? appNames.join(' · ')
          : (info.processName.length > 0 ? info.processName : `进程 ${info.pid}`);
        const memKb = this.procMemKb(info.pid);
        const cpu = this.procCpu(info.pid, ticks);
        procs.push({
          pid: info.pid,
          name: name,
          memKb: memKb,
          cpu: cpu,
          system: appNames.length === 0,
          state: this.procStateLabel(info.state as number),
          bundleName: appNames.length > 0 ? appNames[0] : undefined
        });
      }
      usedApi = procs.length > 0;
    } catch (error) {
      usedApi = false;
    }
    if (!usedApi) {
      let names: string[] = [];
      try {
        names = fs.listFileSync('/proc');
      } catch (error) {
        names = [];
      }
      for (const entry of names) {
        if (!/^\d+$/.test(entry)) {
          continue;
        }
        const pid = parseInt(entry, 10);
        const comm = this.readTextSafe(`/proc/${pid}/comm`).trim();
        if (comm.length === 0) {
          continue;
        }
        const cmdline = this.readTextSafe(`/proc/${pid}/cmdline`);
        const system = cmdline.length === 0;
        const memKb = this.procMemKb(pid);
        const cpu = this.procCpu(pid, ticks);
        if (system && memKb < 1024) {
          continue;
        }
        procs.push({
          pid: pid,
          name: comm,
          memKb: memKb,
          cpu: cpu,
          system: system,
          state: system ? '系统' : '应用'
        });
      }
    }
    // Mission records stay available through MANAGE_MISSIONS even when the
    // token does not hold GET_RUNNING_INFO, so open apps remain listed.
    const tasks = await this.sampleMissions();
    for (const task of tasks) {
      const shadowed = procs.find((proc: SysProcess) =>
        proc.bundleName !== undefined && proc.bundleName === task.bundleName);
      if (shadowed === undefined) {
        procs.push(task);
      }
    }
    const liveMirror = this.readTextSafe(`${getContext(this).filesDir}/proc_live.txt`);
    if (liveMirror.length > 0) {
      const cpuLine = this.liveMirrorLine('CPU ');
      let mirrorTotal = 0;
      const cpuParts = cpuLine.trim().split(/\s+/);
      if (cpuParts[0] === 'cpu') {
        for (let i = 1; i < cpuParts.length && i <= 8; i++) {
          const value = parseInt(cpuParts[i], 10);
          if (!Number.isNaN(value)) {
            mirrorTotal += value;
          }
        }
      }
      const snapshotDenom = mirrorTotal - this.mirrorTotalPrev;
      const freshSnapshot = snapshotDenom > 0;
      const liveMem = new Map<number, number>();
      const liveTicks = new Map<number, number>();
      for (const line of liveMirror.split('\n')) {
        if (!line.startsWith('P ')) {
          continue;
        }
        const parts = line.substring(2).trim().split(/\s+/);
        const pid = parseInt(parts[0] ?? '', 10);
        const tick = parseInt(parts[1] ?? '', 10);
        const pages = parseInt(parts[2] ?? '', 10);
        if (Number.isNaN(pid)) {
          continue;
        }
        if (!Number.isNaN(tick)) {
          liveTicks.set(pid, tick);
        }
        if (!Number.isNaN(pages)) {
          liveMem.set(pid, pages * 4);
        }
      }
      for (const proc of procs) {
        if (proc.missionId !== undefined) {
          continue;
        }
        const mem = liveMem.get(proc.pid);
        if (mem !== undefined) {
          proc.memKb = mem;
        }
        const tick = liveTicks.get(proc.pid);
        if (tick === undefined) {
          continue;
        }
        const prev = this.procTicks.get(proc.pid);
        if (freshSnapshot && prev !== undefined && tick >= prev) {
          proc.cpu = Math.max(0, Math.min(100,
            Math.round((tick - prev) / snapshotDenom * 1000) / 10));
        } else if (freshSnapshot) {
          proc.cpu = 0;
        }
        ticks.set(proc.pid, tick);
      }
      if (freshSnapshot) {
        this.mirrorTotalPrev = mirrorTotal;
        this.procTicks = ticks;
      }
    }
    this.sysRestricted = !this.runInfoGranted();
    this.procTicks = ticks;
    procs.sort((a: SysProcess, b: SysProcess) => {
      if (a.memKb !== b.memKb) {
        return b.memKb - a.memKb;
      }
      return a.pid - b.pid;
    });
    this.sysProcs = procs.slice(0, 96);
    this.sysStatus = procs.length > 0 ? '' : '未获取到运行中的进程与任务';
  }

  private async sampleMissions(): Promise<SysProcess[]> {
    const rows: SysProcess[] = [];
    try {
      const missions = await missionManager.getMissionInfos('', 64);
      for (const mission of missions) {
        const bundleName = mission.want.bundleName || '';
        if (bundleName.length === 0 || bundleName === 'com.ohos.launcher') {
          continue;
        }
        const label = (mission.label || '').trim();
        rows.push({
          pid: mission.missionId,
          name: label.length > 0 ? label : bundleName,
          memKb: -1,
          cpu: -1,
          system: false,
          state: '任务',
          missionId: mission.missionId,
          bundleName: bundleName
        });
      }
    } catch (error) {
      hilog.warn(0x0000, 'DuoDesktop', 'mission list unavailable code=%{public}d',
        (error as BusinessError).code || 0);
    }
    return rows;
  }

  private runInfoGranted(): boolean {
    try {
      const info = bundleManager.getBundleInfoForSelfSync(
        bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION);
      const atMgr = abilityAccessCtrl.createAtManager();
      const status = atMgr.checkAccessTokenSync(info.appInfo.accessTokenId,
        'ohos.permission.GET_RUNNING_INFO' as Permissions);
      return status === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
    } catch (error) {
      return false;
    }
  }

  private procMemKb(pid: number): number {
    const statm = this.readTextSafe(`/proc/${pid}/statm`).trim().split(/\s+/);
    if (statm.length < 2) {
      return -1;
    }
    const pages = parseInt(statm[1], 10);
    return Number.isNaN(pages) ? -1 : pages * 4;
  }

  private procCpu(pid: number, ticks: Map<number, number>): number {
    const stat = this.readTextSafe(`/proc/${pid}/stat`);
    const close = stat.lastIndexOf(')');
    if (close <= 0) {
      return -1;
    }
    const rest = stat.slice(close + 2).trim().split(/\s+/);
    const utime = parseInt(rest[11] ?? '0', 10);
    const stime = parseInt(rest[12] ?? '0', 10);
    const current = (Number.isNaN(utime) ? 0 : utime) + (Number.isNaN(stime) ? 0 : stime);
    ticks.set(pid, current);
    const prev = this.procTicks.get(pid);
    if (prev === undefined || this.ticksDelta <= 0 || current < prev) {
      return 0;
    }
    return Math.max(0, Math.min(100, Math.round((current - prev) / this.ticksDelta * 100)));
  }

  private sysProbeReport(): string {
    const read = (path: string): string => {
      try {
        const text = fs.readTextSync(path);
        return `ok:${text.length}`;
      } catch (error) {
        return `err:${(error as BusinessError).code ?? '?'}`;
      }
    };
    let root = 'err';
    try {
      root = `total:${statvfs.getTotalSizeSync('/')}`;
    } catch (error) {
      root = `err:${(error as BusinessError).code ?? '?'}`;
    }
    return [
      `stat=${read('/proc/stat')}`,
      `meminfo=${read('/proc/meminfo')}`,
      `uptime=${read('/proc/uptime')}`,
      `cpuinfo=${read('/proc/cpuinfo')}`,
      `self_comm=${read(`/proc/${process.pid}/comm`)}`,
      `root_statvfs=${root}`,
      `data_statvfs=${(() => {
        try {
          return `total:${statvfs.getTotalSizeSync('/data')}`;
        } catch (error) {
          return `err:${(error as BusinessError).code ?? '?'}`;
        }
      })()}`,
      `proc_uptime_api=${process.uptime()}`,
      `runinfo_perm=${this.permProbe()}`
    ].join('\n');
  }

  private permProbe(): string {
    try {
      const info = bundleManager.getBundleInfoForSelfSync(
        bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION);
      const atMgr = abilityAccessCtrl.createAtManager();
      const check = (perm: string): string => {
        try {
          return `${atMgr.checkAccessTokenSync(info.appInfo.accessTokenId, perm as Permissions)}`;
        } catch (error) {
          return `e${(error as BusinessError).code ?? '?'}`;
        }
      };
      return `token=${info.appInfo.accessTokenId} version=${info.versionCode}` +
        ` runinfo=${check('ohos.permission.GET_RUNNING_INFO')}` +
        ` missions=${check('ohos.permission.MANAGE_MISSIONS')}` +
        ` notif=${check('ohos.permission.NOTIFICATION_CONTROLLER')}`;
    } catch (error) {
      return `err:${(error as BusinessError).code ?? '?'}`;
    }
  }

  private refreshDisks(): void {
    const list: SysDisk[] = [];
    const liveTotal = new Map<string, number>();
    const liveFree = new Map<string, number>();
    const mirror = this.readTextSafe(`${getContext(this).filesDir}/proc_live.txt`);
    for (const line of mirror.split('\n')) {
      if (!line.startsWith('D ')) {
        continue;
      }
      const parts = line.substring(2).trim().split(/\s+/);
      const mount = parts[0] ?? '';
      const total = parseInt(parts[1] ?? '', 10);
      const free = parseInt(parts[2] ?? '', 10);
      if (mount.length === 0 || Number.isNaN(total) || Number.isNaN(free) || total <= 0) {
        continue;
      }
      liveTotal.set(mount, total * 1024);
      liveFree.set(mount, free * 1024);
    }
    const specs: string[][] = [
      ['系统盘', '/'],
      ['数据盘', '/data'],
      ['外部存储', '/storage']
    ];
    for (const spec of specs) {
      const total = liveTotal.get(spec[1]);
      const free = liveFree.get(spec[1]);
      if (total !== undefined && free !== undefined) {
        list.push({ label: spec[0], mount: spec[1], total: total, free: free });
        continue;
      }
      try {
        if (!fs.accessSync(spec[1])) {
          continue;
        }
        const totalSize = statvfs.getTotalSizeSync(spec[1]);
        const freeSize = statvfs.getFreeSizeSync(spec[1]);
        if (totalSize > 0) {
          list.push({ label: spec[0], mount: spec[1], total: totalSize, free: freeSize });
        }
      } catch (error) {
        continue;
      }
    }
    this.sysDisks = list;
    if (list.length === 0) {
      this.sysStatus = '无法读取磁盘信息';
    }
  }

  private refreshDevices(): void {
    const items: SysDevice[] = [];
    const model = this.sysParam('const.product.model');
    const brand = this.sysParam('const.product.brand');
    items.push({
      group: '计算机',
      name: model.length > 0 ? model : 'Revolution III',
      detail: `${brand.length > 0 ? brand : 'Smartisan'} · ${this.sysVersionText()}`
    });
    const cpuinfo = this.readTextSafe('/proc/cpuinfo');
    let cpuName = '';
    for (const line of cpuinfo.split('\n')) {
      const match = line.match(/^(model name|Hardware|Processor|CPU model)\s*:\s*(.+)$/);
      if (match !== null) {
        cpuName = match[2].trim();
        break;
      }
    }
    const cores = (cpuinfo.match(/^processor\s*:/gm) ?? []).length;
    items.push({
      group: '处理器',
      name: cpuName.length > 0 ? cpuName : '处理器',
      detail: `${cores > 0 ? cores : this.cpuCountFallback()} 个逻辑处理器`
    });
    if (this.sysMemTotalKb > 0) {
      items.push({
        group: '内存',
        name: '物理内存',
        detail: `${this.fmtKb(this.sysMemTotalKb)}，当前使用 ${this.fmtKb(this.sysMemUsedKb)}`
      });
    }
    items.push({
      group: '显示适配器',
      name: 'TNT 桌面合成器',
      detail: `${Math.round(this.screenWidth)} × ${Math.round(this.screenHeight)} 虚拟分辨率`
    });
    const blocks: string[] = this.listDirSafe('/sys/block');
    for (const block of blocks) {
      if (block.startsWith('loop') || block.startsWith('ram') || block.startsWith('zram')) {
        continue;
      }
      const sectors = parseInt(this.readTextSafe(`/sys/block/${block}/size`).trim(), 10);
      const removable = this.readTextSafe(`/sys/block/${block}/removable`).trim();
      items.push({
        group: '存储控制器',
        name: block,
        detail: sectors > 0 ? `${this.fmtBytes(sectors * 512)}${removable === '1' ? ' · 可移动' : ''}` : '块设备'
      });
    }
    const nets: string[] = this.listDirSafe('/sys/class/net');
    let fault: string = '';
    for (const net of nets) {
      if (net === 'lo') {
        continue;
      }
      let physical = false;
      try {
        physical = fs.accessSync(`/sys/class/net/${net}/device`);
      } catch (error) {
        physical = false;
      }
      const oper = this.readTextSafe(`/sys/class/net/${net}/operstate`).trim();
      const down = oper === 'down' || oper === 'lowerlayerdown' || oper === 'notpresent';
      const alert = physical && down;
      if (alert && fault.length === 0) {
        fault = net;
      }
      const carrier = this.readTextSafe(`/sys/class/net/${net}/carrier`).trim();
      const stateText = oper.length > 0 ? oper : (carrier === '1' ? 'up' : 'unknown');
      items.push({
        group: '网络适配器',
        name: net,
        detail: !physical ? `虚拟接口 · ${stateText}` :
          (down ? `连接中断 · ${stateText}` : `以太网 / 无线网卡 · ${stateText}`),
        alert: alert
      });
    }
    this.netFaultIface = fault;
    this.netAssistantOpen = fault.length > 0;
    if (fault.length > 0) {
      this.netAssistantStatus = '正在确认网络状态…';
      this.netAssistantChecked = false;
      setTimeout(() => {
        if (this.destroyed) {
          return;
        }
        const now = this.readTextSafe(`/sys/class/net/${fault}/operstate`).trim();
        this.netAssistantChecked = true;
        this.netAssistantStatus = now === 'up'
          ? '连接已恢复'
          : '仍未连接，请检查网络连接';
      }, 2600);
    }
    const kernel = this.readTextSafe('/proc/version').trim();
    items.push({
      group: '系统设备',
      name: '内核',
      detail: kernel.length > 0 ? kernel : 'OpenHarmony'
    });
    items.push({
      group: '系统设备',
      name: '系统运行时间',
      detail: this.sysUptime.length > 0 ? this.sysUptime : '—'
    });
    this.sysDevices = items;
  }

  private listDirSafe(path: string): string[] {
    try {
      return fs.listFileSync(path);
    } catch (error) {
      return [];
    }
  }

  private endSysProcess(item: SysProcess): void {
    if (item.system) {
      this.notify('系统进程受保护，无法结束');
      return;
    }
    if (item.missionId !== undefined) {
      const missionId = item.missionId;
      missionManager.clearMission(missionId).then(() => {
        if (this.destroyed) {
          return;
        }
        this.notify(`已结束 ${item.name}`);
        this.sysSelectedPid = -1;
        this.sampleProcesses();
      }).catch((error: BusinessError) => {
        if (this.destroyed) {
          return;
        }
        this.notify(`无法结束 ${item.name}：${error.message || '系统拒绝'}`);
      });
      return;
    }
    let ok = false;
    try {
      ok = process.kill(9, item.pid);
    } catch (error) {
      ok = false;
    }
    this.notify(ok ? `已结束 ${item.name}` : `无法结束 ${item.name}`);
    this.sysSelectedPid = -1;
    setTimeout(() => {
      if (this.sysOpen) {
        this.sampleCpu();
        this.sampleMem();
        this.sampleProcesses();
      }
    }, 500);
  }

  private selectedProc(): SysProcess | undefined {
    return this.sysProcs.find((item: SysProcess) => item.pid === this.sysSelectedPid);
  }

  private procIdText(item: SysProcess): string {
    return item.missionId !== undefined ? `任务 #${item.pid}` : `${item.pid}`;
  }

  private procCount(): number {
    let count = 0;
    for (const item of this.sysProcs) {
      if (item.missionId === undefined) {
        count++;
      }
    }
    return count;
  }

  private procSummary(): string {
    let tasks = 0;
    for (const item of this.sysProcs) {
      if (item.missionId !== undefined) {
        tasks++;
      }
    }
    const procs = this.sysProcs.length - tasks;
    const cpuText = this.sysCpuKnown ? `${this.sysCpu}%` : '—';
    const memText = this.sysMemTotalKb > 0
      ? `${this.fmtKb(this.sysMemUsedKb)} / ${this.fmtKb(this.sysMemTotalKb)}`
      : '—';
    return `${procs} 个进程 · ${tasks} 个任务 · CPU ${cpuText} · 内存 ${memText}` +
      (this.sysRestricted ? ' · 受限模式' : '');
  }

  private deviceGroups(): string[] {
    const groups: string[] = [];
    for (const item of this.sysDevices) {
      if (!groups.includes(item.group)) {
        groups.push(item.group);
      }
    }
    return groups;
  }

  private devicesOf(group: string): SysDevice[] {
    return this.sysDevices.filter((item: SysDevice) => item.group === group);
  }

  private fmtBytes(bytes: number): string {
    if (!(bytes >= 0)) {
      return '—';
    }
    const units: string[] = ['B', 'KB', 'MB', 'GB', 'TB'];
    let value = bytes;
    let unit = 0;
    while (value >= 1024 && unit < units.length - 1) {
      value = value / 1024;
      unit++;
    }
    return `${value >= 100 ? value.toFixed(0) : value.toFixed(1)} ${units[unit]}`;
  }

  private fmtKb(kb: number): string {
    return this.fmtBytes(kb * 1024);
  }

  private fmtUptime(seconds: number): string {
    if (!(seconds > 0)) {
      return '—';
    }
    const days = Math.floor(seconds / 86400);
    const hours = Math.floor((seconds % 86400) / 3600);
    const minutes = Math.floor((seconds % 3600) / 60);
    if (days > 0) {
      return `${days} 天 ${hours} 小时`;
    }
    return hours > 0 ? `${hours} 小时 ${minutes} 分` : `${minutes} 分`;
  }

  private sysToolTitle(): string {
    if (this.sysTab === 'disk') {
      return '磁盘工具';
    }
    return this.sysTab === 'device' ? '设备管理器' : '任务管理器';
  }

  private diskUsedPercent(disk: SysDisk): number {
    if (disk.total <= 0) {
      return 0;
    }
    return Math.max(0, Math.min(100, Math.round((disk.total - disk.free) / disk.total * 100)));
  }

  private openStore(name: string): Promise<preferences.Preferences> {
    let promise: Promise<preferences.Preferences>;
    try {
      promise = preferences.getPreferences(getContext(this), name);
    } catch (error) {
      hilog.error(0x0000, 'R3DBG', 'getPreferences(%{public}s) threw: %{public}s',
        name, (error as BusinessError).message || 'unknown');
      return Promise.reject<preferences.Preferences>(error as BusinessError);
    }
    promise.catch((error: BusinessError) => {
      hilog.error(0x0000, 'R3DBG', 'getPreferences(%{public}s) rejected: %{public}d %{public}s',
        name, error.code, error.message || 'unknown');
    });
    return promise;
  }

  private stateFile(name: string): string {
    try {
      return `${getContext(this).filesDir}/${name}`;
    } catch (error) {
      return '';
    }
  }

  private readStateFile(name: string): string {
    const path = this.stateFile(name);
    if (!path) {
      return '';
    }
    try {
      if (!fs.accessSync(path)) {
        return '';
      }
      return fs.readTextSync(path);
    } catch (error) {
      return '';
    }
  }

  private writeStateFile(name: string, content: string): void {
    const path = this.stateFile(name);
    if (!path) {
      return;
    }
    try {
      const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      fs.writeSync(file.fd, content);
      fs.closeSync(file);
    } catch (error) {
      hilog.error(0x0000, 'R3DBG', 'writeStateFile(%{public}s) failed: %{public}s',
        name, (error as BusinessError).message || 'unknown');
    }
  }

  private parseStateNotes(raw: string): QuickNote[] {
    if (!raw) {
      return [];
    }
    try {
      const parsed = JSON.parse(raw) as QuickNote[];
      if (!Array.isArray(parsed)) {
        return [];
      }
      const notes: QuickNote[] = [];
      for (const item of parsed) {
        if (item && typeof item.id === 'number' && typeof item.text === 'string' &&
          typeof item.createdAt === 'string') {
          notes.push(item);
        }
      }
      return notes;
    } catch (error) {
      return [];
    }
  }

  private applyHabitFallback(): void {
    try {
      const habit = systemParameter.getSync('persist.smartisan.window.buttons', '');
      if (habit === 'mac' || habit === 'windows') {
        this.windowHabit = habit;
      }
    } catch (error) {
    }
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
      hilog.info(0x0000, 'R3DBG', 'notes count raw=%{public}s type=%{public}s',
        JSON.stringify(storedCount), typeof storedCount);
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
      hilog.info(0x0000, 'R3DBG', 'notes loaded=%{public}d', loaded.length);
      if (!this.notesDirty && loaded.length === 0) {
        const fallback = this.parseStateNotes(this.readStateFile(NOTE_STATE_FILE));
        if (fallback.length > 0) {
          for (const note of fallback) {
            loaded.push(note);
          }
          hilog.info(0x0000, 'R3DBG', 'notes fallback=%{public}d', fallback.length);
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
          important: parsed.important === true,
          category: typeof parsed.category === 'number' && parsed.category >= 0 && parsed.category <= 4
            ? Math.floor(parsed.category) : 0,
          audio: typeof parsed.audio === 'string' ? parsed.audio : undefined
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
      important: note.important,
      category: note.category,
      audio: note.audio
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
      this.writeStateFile(NOTE_STATE_FILE, JSON.stringify(snapshot));
      try {
        const store = await this.noteStorePromise;
        if (store) {
          for (let index = 0; index < snapshot.length; index++) {
            await store.put(`capsule_${index}`, JSON.stringify(snapshot[index]));
          }
          for (let index = snapshot.length; index < this.noteCount; index++) {
            await store.delete(`capsule_${index}`);
          }
          await store.put('capsule_count', snapshot.length);
          await store.flush();
        }
      } catch (error) {
        hilog.error(0x0000, 'R3DBG', 'notes preferences save failed: %{public}s',
          (error as BusinessError).message || 'unknown');
      }
      this.noteCount = snapshot.length;
      if (revision === this.noteRevision) {
        this.notesDirty = false;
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
    // Local transcription servers run on the host/LAN over plain http.
    const lanUrl = /^http:\/\/(?:10\.\d{1,3}\.\d{1,3}\.\d{1,3}|192\.168\.\d{1,3}\.\d{1,3}|172\.(?:1[6-9]|2\d|3[01])\.\d{1,3}\.\d{1,3})(?::\d+)?(?:\/|$)/i.test(baseUrl);
    if (!secureUrl && !loopbackUrl && !lanUrl) {
      this.aiError = 'API 地址必须使用 https://；本机或局域网地址可使用 http://';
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
      this.syncOverlayConfig();
      this.syncOverlayAi();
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
    this.aiPanelOffset = this.aiPanelHiddenX;
    if (this.aiPanelTimer >= 0) {
      clearTimeout(this.aiPanelTimer);
    }
    this.aiPanelTimer = setTimeout(() => {
      this.aiPanelMounted = false;
      this.aiPanelTimer = -1;
    }, 220);
    this.hideAiFloat();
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
          updated.category = this.noteCategory;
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
        important: false,
        category: this.noteCategory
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
    this.noteCategory = note.category ?? 0;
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
    const time = Date.parse(value ?? '');
    if (isNaN(time)) {
      return '早前';
    }
    const date = new Date(time);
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
      if (this.dockMenuOpen) {
        this.dockMenuOpen = false;
        event.stopPropagation();
        return;
      }
      if (this.sysOpen) {
        this.closeSysTools();
        event.stopPropagation();
        return;
      }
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
      if (this.capsuleVoiceOpen) {
        this.closeCapsuleVoice();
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
        return;
      }
      if (this.smApp !== 'none') {
        if (this.smApp === 'files' && this.fmSelected !== 'root') {
          this.fmSelected = 'root';
        } else {
          this.closeSmartisan();
        }
        event.stopPropagation();
      }
    }
  }

  private isPhoneApp(app: DesktopApp): boolean {
    if (SA_ICON_BUNDLES[app.bundleName] === 'sa-phone.png') {
      return true;
    }
    return /phone|dial|call|telephon|电话|拨号|通话|联系人|通讯录/i.test(`${app.name} ${app.bundleName}`);
  }

  private collapsePhoneApps(apps: DesktopApp[]): DesktopApp[] {
    let best: DesktopApp | undefined = undefined;
    let bestScore = -1;
    for (const app of apps) {
      if (!this.isPhoneApp(app)) {
        continue;
      }
      let score = 0;
      if (SA_ICON_BUNDLES[app.bundleName] === 'sa-phone.png') {
        score += 4;
      }
      if (app.bundleName === 'com.ohos.callui') {
        score += 3;
      }
      if (/dial/i.test(app.bundleName)) {
        score += 2;
      }
      if (app.system) {
        score += 1;
      }
      if (score > bestScore) {
        bestScore = score;
        best = app;
      }
    }
    if (best === undefined) {
      return apps;
    }
    return apps.filter((app: DesktopApp) => !this.isPhoneApp(app) || app.key === best?.key);
  }

  private preferApp(candidate: DesktopApp, existing: DesktopApp): boolean {
    const candidateMapped = SA_ICON_BUNDLES[candidate.bundleName] !== undefined;
    const existingMapped = SA_ICON_BUNDLES[existing.bundleName] !== undefined;
    if (candidateMapped !== existingMapped) {
      return candidateMapped;
    }
    if (candidate.system !== existing.system) {
      return candidate.system;
    }
    return candidate.bundleName.length < existing.bundleName.length;
  }

  private tileColor(item: DesktopApp): string {
    const palette = ['#5B6770', '#6B7A8F', '#7A6A5F', '#5F7A6A', '#75638C', '#8C6363', '#4F6D7A', '#6E6A5E'];
    let hash = 0;
    for (let i = 0; i < item.key.length; i++) {
      hash = (hash * 31 + item.key.charCodeAt(i)) & 0x7fffffff;
    }
    return palette[hash % palette.length];
  }

  private smartisanIconFile(item: DesktopApp): string {
    const byBundle = SA_ICON_BUNDLES[item.bundleName];
    if (byBundle !== undefined) {
      return byBundle;
    }
    const byName = SA_ICON_NAMES[item.name.trim().toLowerCase()];
    if (byName !== undefined) {
      return byName;
    }
    if (this.isPhoneApp(item)) {
      return 'sa-phone.png';
    }
    return '';
  }

  @Builder
  private appIcon(item: DesktopApp, size: number = 52) {
    if (this.smartisanIconFile(item).length > 0 && this.saResource[this.smartisanIconFile(item)] !== undefined) {
      Image(this.saResource[this.smartisanIconFile(item)])
        .width(size)
        .height(size)
        .objectFit(ImageFit.Contain)
        .draggable(false)
    } else if (this.icons[item.key] !== undefined && this.icons[item.key].length > 0) {
      Image(this.icons[item.key])
        .width(size)
        .height(size)
        .objectFit(ImageFit.Contain)
        .draggable(false)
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
      .backgroundColor(item.system ? '#3F4448' : this.tileColor(item))
      .justifyContent(FlexAlign.Center)
    }
  }

  @Builder
  private appTile(item: DesktopApp, showPin: boolean = false) {
    Column() {
      Column() {
        this.appIcon(item, this.px(TNT_ICON))
      }
      .width(this.px(TNT_ICON_SHADOW))
      .height(this.px(TNT_ICON_SHADOW))
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Center)
      .margin({ top: this.px(TNT_ICON_OFFSET_Y) })

      Text(item.name)
        .fontSize(this.labelSize())
        .fontColor(Color.White)
        .fontFamily(TNT_FONT_FAMILY)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
        .textAlign(TextAlign.Center)
        .margin({ top: this.px(4) })
        .shadow({ radius: 8, color: '#99000000', offsetX: 0, offsetY: 1 })

      if (showPin) {
        Text(this.pins.includes(item.bundleName) ? '已固定' : '固定')
          .fontSize(11)
          .fontColor(this.pins.includes(item.bundleName) ? ACCENT : '#D8D5CF')
          .width('100%')
          .textAlign(TextAlign.Center)
          .margin({ top: 3 })
          .shadow({ radius: 6, color: '#88000000', offsetX: 0, offsetY: 1 })
      }
    }
    .width(this.px(TNT_CELL_W))
    .height(this.px(TNT_CELL_H))
    .justifyContent(FlexAlign.Start)
    .onClick(() => this.launch(item))
    .gesture(LongPressGesture({ repeat: false, duration: 500 })
      .onAction((event: GestureEvent) => {
        const fingers = event.fingerList;
        if (fingers !== undefined && fingers.length > 0) {
          this.openAppMenuAt(item, fingers[0].globalX, fingers[0].globalY);
        }
      }))
    .onMouse((event: MouseEvent) => {
      if (event.button === MouseButton.Right && event.action === MouseAction.Press) {
        this.selected = item;
        this.openAppMenuAt(item, event.windowX, event.windowY);
      }
    })
  }

  private dockHoverKeyFor(item: DesktopApp | undefined, isAllApps: boolean): string {
    return isAllApps ? 'dock-allapps' : (item !== undefined ? `dock-${item.key}` : '');
  }

  private dockCellHovered(item: DesktopApp | undefined, isAllApps: boolean): boolean {
    const key = this.dockHoverKeyFor(item, isAllApps);
    return key.length > 0 && this.dockHoverKey === key;
  }

  @Builder
  private dockCell(item: DesktopApp | undefined, isAllApps: boolean) {
    Column() {
      Stack() {
        if (isAllApps) {
          Image($rawfile('sa-launcher.png'))
            .width(this.px(TNT_ICON))
            .height(this.px(TNT_ICON))
            .objectFit(ImageFit.Contain)
        } else if (item !== undefined) {
          this.appIcon(item, this.px(TNT_ICON))
        }
      }
      .width(this.px(TNT_ICON))
      .height(this.px(TNT_ICON))
      .shadow({
        radius: this.dockCellHovered(item, isAllApps) ? this.px(11) : this.px(6),
        color: this.dockCellHovered(item, isAllApps) ? '#38000000' : '#1F000000',
        offsetX: 0,
        offsetY: this.px(2)
      })
      .animation({ duration: 140, curve: Curve.EaseOut })
    }
    .width(this.px(TNT_DOCK_W))
    .height(this.px(TNT_DOCK_CELL_H))
    .justifyContent(FlexAlign.Center)
    .scale({
      x: this.dockCellHovered(item, isAllApps) ? 1.055 : 1,
      y: this.dockCellHovered(item, isAllApps) ? 1.055 : 1
    })
    .animation({ duration: 140, curve: Curve.EaseOut })
    .onHover((isHover: boolean) => {
      const key = this.dockHoverKeyFor(item, isAllApps);
      if (key.length === 0) {
        return;
      }
      if (isHover) {
        this.dockHoverKey = key;
      } else if (this.dockHoverKey === key) {
        this.dockHoverKey = '';
      }
    })
    .onClick(() => {
      if (isAllApps) {
        if (this.tab === 'apps') {
          this.openWorkspace();
        } else {
          this.openApps();
        }
      } else if (item !== undefined) {
        this.launch(item);
      }
    })
    .allowDrop([UTD.UniformDataType.PLAIN_TEXT, UTD.UniformDataType.FILE])
    .onDrop((event?: DragEvent) => {
      if (!isAllApps && item !== undefined) {
        void this.dropOnApp(item, event);
      } else {
        event?.setResult(DragResult.DRAG_SUCCESSFUL);
        this.closeOneStep();
        this.openApps();
      }
    })
    .gesture(LongPressGesture({ repeat: false, duration: 500 })
      .onAction((event: GestureEvent) => {
        const fingers = event.fingerList;
        if (fingers !== undefined && fingers.length > 0) {
          if (!isAllApps && item !== undefined) {
            this.openAppMenuAt(item, fingers[0].globalX, fingers[0].globalY);
          } else {
            this.openDockMenuAt(fingers[0].globalX, fingers[0].globalY);
          }
        }
      }))
    .onMouse((event: MouseEvent) => {
      if (event.button !== MouseButton.Right || event.action !== MouseAction.Press) {
        return;
      }
      if (!isAllApps && item !== undefined) {
        this.openAppMenuAt(item, event.windowX, event.windowY);
      } else {
        this.openDockMenuAt(event.windowX, event.windowY);
      }
    })
  }

  @Builder
  private bottomDock() {
    this.dockBar(false)
  }

  @Builder
  private topDock() {
    this.dockBar(true)
  }

  @Builder
  private dockBar(onTop: boolean) {
    Stack({ alignContent: onTop ? Alignment.Top : Alignment.Bottom }) {
      Row()
        .width('100%')
        .height(this.px(TNT_DOCK_CELL_H))
        .backgroundColor(DOCK_BG)
    .backgroundBlurStyle(BlurStyle.Thin, { colorMode: ThemeColorMode.LIGHT })
        .linearGradient({
          angle: onTop ? 0 : 180,
          colors: [['#2EFFFFFF', 0.0], ['#00000000', 0.42]]
        })
        .border({
          width: onTop ? { bottom: 1 } : { top: 1 },
          color: '#4DFFFFFF'
        })
        .onMouse((event: MouseEvent) => this.onDockMouse(event))

      Row() {
        if (onTop) {
          this.dockCircleCell('grid')
          this.dockCircleCell('search')
          this.dockCircleCell('tasks')
          this.dockCircleCell('files')
          this.dockCapsuleCell()
          this.dockCell(undefined, true)
          this.dockAiCell()
        } else {
          this.dockCircleCell('grid')
          this.dockCircleCell('search')
          this.dockCircleCell('tasks')
          this.dockCircleCell('files')
        }

        ForEach(this.dockApps(), (item: DesktopApp) => {
          this.dockCell(item, false)
        }, (item: DesktopApp) => item.key)

        if (!onTop) {
          this.dockCapsuleCell()
          this.dockAiCell()
        }
      }
      .height(this.px(TNT_DOCK_CELL_H))
      .justifyContent(FlexAlign.Center)

      Row({ space: this.px(2) }) {
        this.dockTimeCell()
        if (onTop) {
          this.dockSearchCell()
        }
        this.dockPanelArrow()
      }
      .width('100%')
      .height(this.px(TNT_DOCK_CELL_H))
      .padding({ right: this.px(12) })
      .justifyContent(FlexAlign.End)
      .hitTestBehavior(HitTestMode.Transparent)
    }
    .width('100%')
    .height(this.px(TNT_DOCK_CELL_H))
    .gesture(LongPressGesture({ repeat: false, duration: 600 })
      .onAction((event: GestureEvent) => {
        const fingers = event.fingerList;
        if (fingers !== undefined && fingers.length > 0) {
          this.openDockMenuAt(fingers[0].globalX, fingers[0].globalY);
        }
      }))
  }

  private dockKeyHovered(kind: string): boolean {
    return this.dockHoverKey === `dock-key-${kind}`;
  }

  @Builder
  private dockCircleCell(kind: string) {
    Column() {
      if (kind === 'grid') {
        Image($rawfile('tnt-key-apps.png'))
          .width(this.px(TNT_ICON))
          .height(this.px(TNT_ICON))
          .objectFit(ImageFit.Contain)
          .shadow({
            radius: this.dockKeyHovered(kind) ? this.px(11) : this.px(6),
            color: this.dockKeyHovered(kind) ? '#38000000' : '#1F000000',
            offsetX: 0,
            offsetY: this.px(2)
          })
          .animation({ duration: 140, curve: Curve.EaseOut })
      } else if (kind === 'search') {
        Image($rawfile('tnt-key-search.png'))
          .width(this.px(TNT_ICON))
          .height(this.px(TNT_ICON))
          .objectFit(ImageFit.Contain)
          .shadow({
            radius: this.dockKeyHovered(kind) ? this.px(11) : this.px(6),
            color: this.dockKeyHovered(kind) ? '#38000000' : '#1F000000',
            offsetX: 0,
            offsetY: this.px(2)
          })
          .animation({ duration: 140, curve: Curve.EaseOut })
      } else if (kind === 'tasks') {
        Stack({ alignContent: Alignment.Center }) {
          Stack({ alignContent: Alignment.TopStart }) {
            Column()
              .width(this.px(14))
              .height(this.px(9))
              .borderRadius(this.px(2))
              .border({ width: this.px(1.3), color: '#B8FFFFFF' })
              .position({ x: this.px(1), y: this.px(1) })
            Column()
              .width(this.px(17))
              .height(this.px(11))
              .borderRadius(this.px(2.5))
              .border({ width: this.px(1.7), color: '#F7FFFFFF' })
              .backgroundColor('#14FFFFFF')
              .position({ x: this.px(8), y: this.px(9) })
          }
          .width(this.px(26))
          .height(this.px(21))
        }
        .width(this.px(TNT_ICON))
        .height(this.px(TNT_ICON))
        .borderRadius(this.px(TNT_ICON / 2))
        .backgroundColor(this.overviewOpen ? '#6FA6FF' : '#3D7BF7')
        .border({ width: 1, color: '#3DFFFFFF' })
        .shadow({
          radius: this.dockKeyHovered(kind) ? this.px(14) : this.px(10),
          color: this.dockKeyHovered(kind) ? '#47000000' : '#4D000000',
          offsetX: 0,
          offsetY: this.px(this.dockKeyHovered(kind) ? 4 : 3)
        })
        .animation({ duration: 180, curve: Curve.EaseOut })
      } else {
        Image($rawfile('tnt-key-files.png'))
          .width(this.px(TNT_ICON))
          .height(this.px(TNT_ICON))
          .objectFit(ImageFit.Contain)
          .shadow({
            radius: this.dockKeyHovered(kind) ? this.px(11) : this.px(6),
            color: this.dockKeyHovered(kind) ? '#38000000' : '#1F000000',
            offsetX: 0,
            offsetY: this.px(2)
          })
          .animation({ duration: 140, curve: Curve.EaseOut })
      }
    }
    .width(this.px(TNT_DOCK_W))
    .height(this.px(TNT_DOCK_CELL_H))
    .justifyContent(FlexAlign.Center)
    .scale({ x: this.dockKeyHovered(kind) ? 1.055 : 1, y: this.dockKeyHovered(kind) ? 1.055 : 1 })
    .animation({ duration: 140, curve: Curve.EaseOut })
    .onHover((isHover: boolean) => {
      const key = `dock-key-${kind}`;
      if (isHover) {
        this.dockHoverKey = key;
      } else if (this.dockHoverKey === key) {
        this.dockHoverKey = '';
      }
    })
    .onClick(() => {
      if (kind === 'grid') {
        if (this.tab === 'apps') {
          this.openWorkspace();
        } else {
          this.openApps();
        }
      } else if (kind === 'search') {
        this.openSearch();
      } else if (kind === 'tasks') {
        this.toggleOverview();
      } else {
        this.openDockFiles();
      }
    })
    .gesture(LongPressGesture({ repeat: false, duration: 500 })
      .onAction((event: GestureEvent) => this.onDockLongPress(event)))
    .onMouse((event: MouseEvent) => this.onDockMouse(event))
  }

  @Builder
  private dockSearchCell() {
    Column() {
      Image($rawfile('tnt-key-search.png'))
        .width(this.px(21))
        .height(this.px(21))
        .objectFit(ImageFit.Contain)
    }
    .width(this.px(50))
    .height(this.px(TNT_DOCK_CELL_H))
    .justifyContent(FlexAlign.Center)
    .onClick(() => this.openSearch())
    .onMouse((event: MouseEvent) => this.onDockMouse(event))
  }

  @Builder
  private dockPanelArrow() {
    Column() {
      Stack() {
        Path()
          .commands('M6 14.4 L12 8.4 L18 14.4')
          .stroke('#3A4048')
          .strokeWidth(2)
          .strokeLineCap(LineCapStyle.Round)
          .strokeLineJoin(LineJoinStyle.Round)
          .fill(Color.Transparent)
          .width(this.px(24))
          .height(this.px(24))
          .opacity(this.controlOpen ? 0.95 : 0.72)
          .rotate({ angle: this.controlOpen ? 180 : 0 })
          .animation({ duration: 220, curve: Curve.EaseOut })
      }
      .width(this.px(24))
      .height(this.px(24))
    }
    .width(this.px(34))
    .height(this.px(TNT_DOCK_CELL_H))
    .justifyContent(FlexAlign.Center)
    .onClick(() => this.toggleControlPanel())
    .onMouse((event: MouseEvent) => this.onDockMouse(event))
  }

  private dockCapsuleHovered(): boolean {
    return this.dockHoverKey === 'dock-capsule';
  }

  @Builder
  private dockCapsuleCell() {
    Column() {
      Image($rawfile('sa-pills.png'))
        .width(this.px(TNT_ICON))
        .height(this.px(TNT_ICON))
        .objectFit(ImageFit.Contain)
        .shadow({
          radius: this.dockCapsuleHovered() ? this.px(11) : this.px(6),
          color: this.dockCapsuleHovered() ? '#38000000' : '#1F000000',
          offsetX: 0,
          offsetY: this.px(2)
        })
        .animation({ duration: 140, curve: Curve.EaseOut })
    }
    .width(this.px(TNT_DOCK_W + 6))
    .height(this.px(TNT_DOCK_CELL_H))
    .justifyContent(FlexAlign.Center)
    .scale({ x: this.dockCapsuleHovered() ? 1.055 : 1, y: this.dockCapsuleHovered() ? 1.055 : 1 })
    .animation({ duration: 140, curve: Curve.EaseOut })
    .onHover((isHover: boolean) => {
      if (isHover) {
        this.dockHoverKey = 'dock-capsule';
      } else if (this.dockHoverKey === 'dock-capsule') {
        this.dockHoverKey = '';
      }
    })
    .onClick(() => this.openCapsuleVoice())
    .allowDrop([UTD.UniformDataType.PLAIN_TEXT, UTD.UniformDataType.FILE])
    .onDrop((event?: DragEvent) => {
      void this.dropIntoCapsule(event);
    })
    .gesture(LongPressGesture({ repeat: false, duration: 500 })
      .onAction((event: GestureEvent) => this.onDockLongPress(event)))
    .onMouse((event: MouseEvent) => this.onDockMouse(event))
  }

  private dockAiHovered(): boolean {
    return this.dockHoverKey === 'dock-ai';
  }

  @Builder
  private dockAiCell() {
    Column() {
      Image($rawfile('sa-sidebar.png'))
        .width(this.px(TNT_ICON))
        .height(this.px(TNT_ICON))
        .objectFit(ImageFit.Contain)
        .shadow({
          radius: this.dockAiHovered() ? this.px(11) : this.px(6),
          color: this.dockAiHovered() ? '#38000000' : '#1F000000',
          offsetX: 0,
          offsetY: this.px(2)
        })
        .animation({ duration: 140, curve: Curve.EaseOut })
    }
    .width(this.px(TNT_DOCK_W + 6))
    .height(this.px(TNT_DOCK_CELL_H))
    .justifyContent(FlexAlign.Center)
    .scale({ x: this.dockAiHovered() ? 1.055 : 1, y: this.dockAiHovered() ? 1.055 : 1 })
    .animation({ duration: 140, curve: Curve.EaseOut })
    .onHover((isHover: boolean) => {
      if (isHover) {
        this.dockHoverKey = 'dock-ai';
      } else if (this.dockHoverKey === 'dock-ai') {
        this.dockHoverKey = '';
      }
    })
    .onClick(() => this.openAi())
    .allowDrop([UTD.UniformDataType.PLAIN_TEXT, UTD.UniformDataType.FILE])
    .onDrop((event?: DragEvent) => {
      void this.dropOnAi(event);
    })
    .gesture(LongPressGesture({ repeat: false, duration: 500 })
      .onAction((event: GestureEvent) => this.onDockLongPress(event)))
    .onMouse((event: MouseEvent) => this.onDockMouse(event))
  }

  @Builder
  private batteryGlyph(level: number, light: boolean) {
    Row() {
      Row() {
        Row()
          .width(`${Math.max(8, Math.min(100, level))}%`)
          .height('100%')
          .borderRadius(this.px(2))
          .backgroundColor(light ? '#3A3F45' : '#EAF2FF')
      }
      .width(this.px(19))
      .height(this.px(10))
      .padding(this.px(1.4))
      .borderRadius(this.px(3))
      .border({ width: this.px(1), color: light ? '#5A6068' : '#D7E4F7' })

      Column()
        .width(this.px(2))
        .height(this.px(4))
        .borderRadius(this.px(1))
        .backgroundColor(light ? '#5A6068' : '#D7E4F7')
        .margin({ left: this.px(1) })
    }
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  private dockTimeCell() {
    Row({ space: this.px(9) }) {
      this.batteryGlyph(this.batteryLevel, true)

      Column() {
        Text(this.clock.length > 0 ? this.clock : '00:00')
          .fontSize(this.px(19))
          .fontWeight(FontWeight.Medium)
          .fontColor('#262A2F')
          .fontFamily(TNT_FONT_FAMILY)
          .shadow({ radius: 3, color: '#14000000', offsetX: 0, offsetY: 1 })
        Row({ space: this.px(5) }) {
          Text(`${this.batteryLevel}%`)
            .fontSize(this.px(10))
            .fontColor('#414952')
          Text(this.date)
            .fontSize(this.px(10))
            .fontColor('#5B646E')
            .maxLines(1)
        }
        .margin({ top: this.px(1) })
      }
      .alignItems(HorizontalAlign.Start)
    }
    .height(this.px(TNT_DOCK_CELL_H - 10))
    .padding({ left: this.px(16), right: this.px(6) })
    .borderRadius(this.px(14))
    .onClick(() => this.toggleControlPanel())
    .onMouse((event: MouseEvent) => this.onDockMouse(event))
  }

  @Builder
  private controlGlyph(key: string) {
    Stack() {
      if (key === 'net') {
        Path()
          .commands('M3.5 8.5 A 10.5 10.5 0 0 1 20.5 8.5')
          .stroke('#FFFFFF')
          .strokeWidth(1.7)
          .strokeLineCap(LineCapStyle.Round)
          .fill(Color.Transparent)
        Path()
          .commands('M6.6 12.2 A 6 6 0 0 1 17.4 12.2')
          .stroke('#FFFFFF')
          .strokeWidth(1.7)
          .strokeLineCap(LineCapStyle.Round)
          .fill(Color.Transparent)
        Path()
          .commands('M9.7 15.6 A 2.8 2.8 0 0 1 14.3 15.6')
          .stroke('#FFFFFF')
          .strokeWidth(1.7)
          .strokeLineCap(LineCapStyle.Round)
          .fill(Color.Transparent)
        Ellipse()
          .width(this.px(2.6))
          .height(this.px(2.6))
          .fill('#FFFFFF')
          .position({ x: this.px(10.7), y: this.px(17.2) })
      } else if (key === 'bt') {
        Path()
          .commands('M12 3 L12 21 L17.6 16.4 L6.4 7.6 M6.4 16.4 L17.6 7.6')
          .stroke('#FFFFFF')
          .strokeWidth(1.7)
          .strokeLineJoin(LineJoinStyle.Round)
          .strokeLineCap(LineCapStyle.Round)
          .fill(Color.Transparent)
      } else if (key === 'airdrop') {
        Path()
          .commands('M12 3.5 V13 M8.2 9.4 L12 13.2 L15.8 9.4 M5 16.5 V19 H19 V16.5')
          .stroke('#FFFFFF')
          .strokeWidth(1.7)
          .strokeLineJoin(LineJoinStyle.Round)
          .strokeLineCap(LineCapStyle.Round)
          .fill(Color.Transparent)
      } else if (key === 'mute') {
        Path()
          .commands('M4.5 9.6 V14.4 H8 L12 17.4 V6.6 L8 9.6 Z')
          .stroke('#FFFFFF')
          .strokeWidth(1.6)
          .strokeLineJoin(LineJoinStyle.Round)
          .fill(Color.Transparent)
        Path()
          .commands('M15.5 9.4 L19.5 14.6 M19.5 9.4 L15.5 14.6')
          .stroke('#FFFFFF')
          .strokeWidth(1.6)
          .strokeLineCap(LineCapStyle.Round)
          .fill(Color.Transparent)
      } else if (key === 'volume') {
        Path()
          .commands('M4.5 9.6 V14.4 H8 L12 17.4 V6.6 L8 9.6 Z')
          .stroke('#FFFFFF')
          .strokeWidth(1.6)
          .strokeLineJoin(LineJoinStyle.Round)
          .fill(Color.Transparent)
        Path()
          .commands('M15 9.4 A 3.7 3.7 0 0 1 15 14.6 M17.6 7 A 7.4 7.4 0 0 1 17.6 17')
          .stroke('#FFFFFF')
          .strokeWidth(1.6)
          .strokeLineCap(LineCapStyle.Round)
          .fill(Color.Transparent)
      } else {
        Circle()
          .width(this.px(6.4))
          .height(this.px(6.4))
          .fill('#FFFFFF')
          .position({ x: this.px(8.8), y: this.px(8.8) })
        Path()
          .commands('M12 2.2 V5 M12 19 V21.8 M2.2 12 H5 M19 12 H21.8 M4.9 4.9 L7 7 M17 17 L19.1 19.1 M19.1 4.9 L17 7 M7 17 L4.9 19.1')
          .stroke('#FFFFFF')
          .strokeWidth(1.7)
          .strokeLineCap(LineCapStyle.Round)
          .fill(Color.Transparent)
      }
    }
    .width(this.px(24))
    .height(this.px(24))
  }

  @Builder
  private controlTile(key: string, label: string, on: boolean) {
    Column({ space: this.px(7) }) {
      Stack() {
        if (on) {
          Column()
            .width('100%')
            .height('100%')
            .borderRadius(this.px(16))
            .linearGradient({ angle: 145, colors: [['#F0C287', 0.0], ['#D28B4C', 1.0]] })
        } else {
          Column()
            .width('100%')
            .height('100%')
            .borderRadius(this.px(16))
            .backgroundColor('#B8FFFFFF')
            .border({ width: 1, color: '#D9CFC2' })
        }
        if (on) {
          Column() {
            this.controlGlyph(key)
          }
          .width(this.px(24))
          .height(this.px(24))
        } else {
          Column() {
            this.controlGlyphDark(key)
          }
          .width(this.px(24))
          .height(this.px(24))
        }
      }
      .width(this.px(104))
      .height(this.px(58))
      .shadow({ radius: 10, color: on ? '#59A76A30' : '#1A5B4A32', offsetX: 0, offsetY: 4 })

      Text(label)
        .fontSize(this.px(11))
        .fontColor(on ? '#7A4B20' : '#565049')
        .fontFamily(TNT_FONT_FAMILY)
    }
    .width(this.px(104))
    .onClick(() => this.toggleControl(key))
  }

  @Builder
  private controlGlyphDark(key: string) {
    Stack() {
      this.controlGlyphShape(key, '#544C42')
    }
    .width(this.px(24))
    .height(this.px(24))
  }

  @Builder
  private controlGlyphShape(key: string, color: string) {
    Stack() {
      if (key === 'net') {
        Path()
          .commands('M3.5 8.5 A 10.5 10.5 0 0 1 20.5 8.5')
          .stroke(color)
          .strokeWidth(1.7)
          .strokeLineCap(LineCapStyle.Round)
          .fill(Color.Transparent)
        Path()
          .commands('M6.6 12.2 A 6 6 0 0 1 17.4 12.2')
          .stroke(color)
          .strokeWidth(1.7)
          .strokeLineCap(LineCapStyle.Round)
          .fill(Color.Transparent)
        Path()
          .commands('M9.7 15.6 A 2.8 2.8 0 0 1 14.3 15.6')
          .stroke(color)
          .strokeWidth(1.7)
          .strokeLineCap(LineCapStyle.Round)
          .fill(Color.Transparent)
        Ellipse()
          .width(this.px(2.6))
          .height(this.px(2.6))
          .fill(color)
          .position({ x: this.px(10.7), y: this.px(17.2) })
      } else if (key === 'bt') {
        Path()
          .commands('M12 3 L12 21 L17.6 16.4 L6.4 7.6 M6.4 16.4 L17.6 7.6')
          .stroke(color)
          .strokeWidth(1.7)
          .strokeLineJoin(LineJoinStyle.Round)
          .strokeLineCap(LineCapStyle.Round)
          .fill(Color.Transparent)
      } else if (key === 'airdrop') {
        Path()
          .commands('M12 3.5 V13 M8.2 9.4 L12 13.2 L15.8 9.4 M5 16.5 V19 H19 V16.5')
          .stroke(color)
          .strokeWidth(1.7)
          .strokeLineJoin(LineJoinStyle.Round)
          .strokeLineCap(LineCapStyle.Round)
          .fill(Color.Transparent)
      } else if (key === 'mute') {
        Path()
          .commands('M4.5 9.6 V14.4 H8 L12 17.4 V6.6 L8 9.6 Z')
          .stroke(color)
          .strokeWidth(1.6)
          .strokeLineJoin(LineJoinStyle.Round)
          .fill(Color.Transparent)
        Path()
          .commands('M15.5 9.4 L19.5 14.6 M19.5 9.4 L15.5 14.6')
          .stroke(color)
          .strokeWidth(1.6)
          .strokeLineCap(LineCapStyle.Round)
          .fill(Color.Transparent)
      } else if (key === 'volume') {
        Path()
          .commands('M4.5 9.6 V14.4 H8 L12 17.4 V6.6 L8 9.6 Z')
          .stroke(color)
          .strokeWidth(1.6)
          .strokeLineJoin(LineJoinStyle.Round)
          .fill(Color.Transparent)
        Path()
          .commands('M15 9.4 A 3.7 3.7 0 0 1 15 14.6 M17.6 7 A 7.4 7.4 0 0 1 17.6 17')
          .stroke(color)
          .strokeWidth(1.6)
          .strokeLineCap(LineCapStyle.Round)
          .fill(Color.Transparent)
      } else if (key === 'airplane') {
        Path()
          .commands('M2.6 13.2 L21.4 5.2 L14.2 21.2 L11.4 13.8 Z')
          .fill(color)
          .stroke(color)
          .strokeWidth(0.4)
          .strokeLineJoin(LineJoinStyle.Round)
      } else if (key === 'location') {
        Path()
          .commands('M12 2.8 C8.4 2.8 5.6 5.6 5.6 9.2 C5.6 13.6 12 21 12 21 C12 21 18.4 13.6 18.4 9.2 C18.4 5.6 15.6 2.8 12 2.8 Z')
          .stroke(color)
          .strokeWidth(1.6)
          .strokeLineJoin(LineJoinStyle.Round)
          .fill(Color.Transparent)
        Circle()
          .width(this.px(4.4))
          .height(this.px(4.4))
          .fill(color)
          .position({ x: this.px(9.8), y: this.px(7) })
      } else if (key === 'eye') {
        Path()
          .commands('M2.5 12 C5.4 7.4 8.6 5.5 12 5.5 C15.4 5.5 18.6 7.4 21.5 12 C18.6 16.6 15.4 18.5 12 18.5 C8.6 18.5 5.4 16.6 2.5 12 Z')
          .stroke(color)
          .strokeWidth(1.6)
          .strokeLineJoin(LineJoinStyle.Round)
          .fill(Color.Transparent)
        Circle()
          .width(this.px(5.6))
          .height(this.px(5.6))
          .fill(color)
          .position({ x: this.px(9.2), y: this.px(9.2) })
      } else if (key === 'vpn') {
        Path()
          .commands('M12 2.6 L20 5.9 V11.4 C20 16.4 16.6 20 12 21.4 C7.4 20 4 16.4 4 11.4 V5.9 Z')
          .stroke(color)
          .strokeWidth(1.6)
          .strokeLineJoin(LineJoinStyle.Round)
          .fill(Color.Transparent)
        Path()
          .commands('M8.6 11.9 L11 14.3 L15.6 9.5')
          .stroke(color)
          .strokeWidth(1.7)
          .strokeLineCap(LineCapStyle.Round)
          .strokeLineJoin(LineJoinStyle.Round)
          .fill(Color.Transparent)
      } else if (key === 'caption') {
        Path()
          .commands('M3 5.6 H21 V18.4 H3 Z')
          .stroke(color)
          .strokeWidth(1.6)
          .strokeLineJoin(LineJoinStyle.Round)
          .fill(Color.Transparent)
        Path()
          .commands('M6 11 H18 M6 14.6 H14')
          .stroke(color)
          .strokeWidth(1.6)
          .strokeLineCap(LineCapStyle.Round)
          .fill(Color.Transparent)
      } else if (key === 'read') {
        Path()
          .commands('M12 5.6 C10 3.9 6.6 3.5 3.6 4.6 V18.6 C6.6 17.5 10 17.9 12 19.6 C14 17.9 17.4 17.5 20.4 18.6 V4.6 C17.4 3.5 14 3.9 12 5.6 Z')
          .stroke(color)
          .strokeWidth(1.5)
          .strokeLineJoin(LineJoinStyle.Round)
          .fill(Color.Transparent)
        Path()
          .commands('M12 5.6 V19.6')
          .stroke(color)
          .strokeWidth(1.2)
          .fill(Color.Transparent)
      } else if (key === 'shot') {
        Path()
          .commands('M4 8 H8 L9.4 6 H14.6 L16 8 H20 V18.4 H4 Z')
          .stroke(color)
          .strokeWidth(1.6)
          .strokeLineJoin(LineJoinStyle.Round)
          .fill(Color.Transparent)
        Circle()
          .width(this.px(6))
          .height(this.px(6))
          .stroke(color)
          .strokeWidth(1.6)
          .fill(Color.Transparent)
          .position({ x: this.px(9), y: this.px(9.7) })
      } else if (key === 'record') {
        Path()
          .commands('M12 3.6 A2.8 2.8 0 0 1 14.8 6.4 V12 A2.8 2.8 0 0 1 9.2 12 V6.4 A2.8 2.8 0 0 1 12 3.6 Z')
          .stroke(color)
          .strokeWidth(1.6)
          .strokeLineJoin(LineJoinStyle.Round)
          .fill(Color.Transparent)
        Path()
          .commands('M6.6 11.6 A5.4 5.4 0 0 0 17.4 11.6 M12 17.2 V20.4')
          .stroke(color)
          .strokeWidth(1.6)
          .strokeLineCap(LineCapStyle.Round)
          .fill(Color.Transparent)
      } else if (key === 'awake') {
        Path()
          .commands('M12 3 V20.6 M3 12 H20.6 M5.6 5.6 L18.4 18.4 M18.4 5.6 L5.6 18.4')
          .stroke(color)
          .strokeWidth(1.6)
          .strokeLineCap(LineCapStyle.Round)
          .fill(Color.Transparent)
        Circle()
          .width(this.px(6))
          .height(this.px(6))
          .stroke(color)
          .strokeWidth(1.6)
          .fill(Color.Transparent)
          .position({ x: this.px(9), y: this.px(9) })
      } else if (key === 'hotspot') {
        Path()
          .commands('M4 9.5 A 11.6 11.6 0 0 1 20 9.5 M7.4 12.8 A 7.2 7.2 0 0 1 16.6 12.8 M10.6 16 A 2.8 2.8 0 0 1 13.4 16')
          .stroke(color)
          .strokeWidth(1.7)
          .strokeLineCap(LineCapStyle.Round)
          .fill(Color.Transparent)
        Circle()
          .width(this.px(2.8))
          .height(this.px(2.8))
          .fill(color)
          .position({ x: this.px(10.6), y: this.px(17.6) })
      } else if (key === 'dark') {
        Path()
          .commands('M15.6 3.4 A 8.8 8.8 0 1 0 20.5 15.2 A 6.9 6.9 0 1 1 15.6 3.4 Z')
          .fill(color)
          .stroke(color)
          .strokeWidth(0.4)
          .strokeLineJoin(LineJoinStyle.Round)
      } else {
        Circle()
          .width(this.px(6.4))
          .height(this.px(6.4))
          .fill(color)
          .position({ x: this.px(8.8), y: this.px(8.8) })
        Path()
          .commands('M12 2.2 V5 M12 19 V21.8 M2.2 12 H5 M19 12 H21.8 M4.9 4.9 L7 7 M17 17 L19.1 19.1 M19.1 4.9 L17 7 M7 17 L4.9 19.1')
          .stroke(color)
          .strokeWidth(1.7)
          .strokeLineCap(LineCapStyle.Round)
          .fill(Color.Transparent)
      }
    }
    .width(this.px(24))
    .height(this.px(24))
    .alignContent(Alignment.TopStart)
  }

  @Builder
  private sliderCard(key: string, label: string, value: number) {
    Row({ space: this.px(12) }) {
      Stack() {
        Column()
          .width(this.px(34))
          .height(this.px(34))
          .borderRadius(this.px(11))
          .backgroundColor('#B8FFFFFF')
          .border({ width: 1, color: '#D9CFC2' })
        this.controlGlyphDark(key)
      }
      .width(this.px(34))
      .height(this.px(34))

      Column({ space: this.px(3) }) {
        Row() {
          Text(label)
            .fontSize(this.px(10))
            .fontColor('#7B7368')
          Blank()
          Text(`${Math.round(value)}`)
            .fontSize(this.px(10))
            .fontColor('#9A8F80')
        }
        .width('100%')

        Slider({ value: value, min: 0, max: 100, style: SliderStyle.InSet })
          .width('100%')
          .selectedColor('#C8925B')
          .trackColor('#33A89786')
          .blockColor('#FFFDF9')
          .trackThickness(this.px(4))
          .onChange((v: number, mode: SliderChangeMode) => {
            if (key === 'volume') {
              this.volumeVal = v;
            } else {
              this.brightnessVal = v;
              this.applyWindowBrightness(v);
            }
            if (mode === SliderChangeMode.End) {
              this.persistControl();
            }
          })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .padding({ left: this.px(12), right: this.px(14), top: this.px(10), bottom: this.px(10) })
    .borderRadius(this.px(16))
    .backgroundColor('#66FFFFFF')
    .border({ width: 1, color: '#59FFFFFF' })
  }

  private toggleValue(key: string): boolean {
    if (key === 'net') {
      return this.netOn;
    }
    if (key === 'bt') {
      return this.btOn;
    }
    if (key === 'airdrop') {
      return this.airdropOn;
    }
    if (key === 'mute') {
      return this.muteOn;
    }
    return this.darkOn;
  }

  private sliderValue(key: string): number {
    return key === 'volume' ? this.volumeVal : this.brightnessVal;
  }

  @Builder
  private panelToggle(key: string, label: string) {
    Column({ space: this.px(6) }) {
      Stack() {
        Column()
          .width('100%')
          .height('100%')
          .borderRadius(this.px(15))
          .backgroundColor(key === 'dark' && this.toggleValue(key) ? '#4A4E55' : (this.toggleValue(key) ? '#2E4A6E' : '#1AFFFFFF'))
        Column() {
          this.controlGlyphShape(key, key === 'dark' && this.toggleValue(key) ? INK : (this.toggleValue(key) ? '#7FB0FF' : MUTED))
        }
      }
      .width(this.px(64))
      .height(this.px(56))

      Text(label)
        .fontSize(this.px(10))
        .fontColor(this.toggleValue(key) ? INK : MUTED)
        .fontFamily(TNT_FONT_FAMILY)
        .maxLines(1)
    }
    .width(this.px(64))
    .onClick(() => {
      if (key === 'dark') {
        this.toggleDark();
      } else {
        this.toggleControl(key);
      }
    })
  }

  @Builder
  private panelSlider(key: string, label: string) {
    Column({ space: this.px(2) }) {
      Row({ space: this.px(4) }) {
        this.controlGlyphShape(key, PANEL_MUTED)
        Text(label)
          .fontSize(this.px(11))
          .fontColor(PANEL_INK)
          .fontFamily(TNT_FONT_FAMILY)
        Blank()
        Text(`${Math.round(this.sliderValue(key))}%`)
          .fontSize(this.px(10))
          .fontColor(PANEL_FAINT)
      }
      .width('100%')
      .padding({ left: this.px(2) })

      Slider({ value: this.sliderValue(key), min: 0, max: 100, style: SliderStyle.InSet })
        .width('100%')
        .selectedColor('#3D7BF7')
        .trackColor('#1F000000')
        .blockColor(PANEL_INK)
        .trackThickness(this.px(14))
        .onChange((v: number, mode: SliderChangeMode) => {
          if (key === 'volume') {
            this.volumeVal = v;
          } else {
            this.brightnessVal = v;
            this.applyWindowBrightness(v);
          }
          if (mode === SliderChangeMode.End) {
            this.persistControl();
          }
        })
    }
    .layoutWeight(1)
    .padding({ left: this.px(12), right: this.px(12), top: this.px(9), bottom: this.px(5) })
    .borderRadius(this.px(14))
    .backgroundColor('#0F000000')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private habitRow() {
    Row({ space: this.px(10) }) {
      Column({ space: this.px(1) }) {
        Text('窗口习惯')
          .fontSize(this.px(11))
          .fontColor(INK)
          .fontFamily(TNT_FONT_FAMILY)
        Text(this.windowHabit === 'mac' ? '红绿灯在左上角' : '按钮在右上角')
          .fontSize(this.px(9))
          .fontColor(FAINT)
      }
      .alignItems(HorizontalAlign.Start)

      Blank()

      Row({ space: this.px(2) }) {
        Text('Mac')
          .fontSize(this.px(11))
          .fontWeight(this.windowHabit === 'mac' ? FontWeight.Medium : FontWeight.Normal)
          .fontColor(this.windowHabit === 'mac' ? INK : MUTED)
          .textAlign(TextAlign.Center)
          .width(this.px(56))
          .height(this.px(26))
          .borderRadius(this.px(8))
          .backgroundColor(this.windowHabit === 'mac' ? '#4AFFFFFF' : Color.Transparent)
          .shadow(this.windowHabit === 'mac' ? { radius: 3, color: '#1F000000', offsetY: 1 } : { radius: 0, color: '#00000000', offsetY: 0 })
          .onClick(() => this.setWindowHabit('mac'))
        Text('Windows')
          .fontSize(this.px(11))
          .fontWeight(this.windowHabit === 'windows' ? FontWeight.Medium : FontWeight.Normal)
          .fontColor(this.windowHabit === 'windows' ? INK : MUTED)
          .textAlign(TextAlign.Center)
          .width(this.px(64))
          .height(this.px(26))
          .borderRadius(this.px(8))
          .backgroundColor(this.windowHabit === 'windows' ? '#4AFFFFFF' : Color.Transparent)
          .shadow(this.windowHabit === 'windows' ? { radius: 3, color: '#1F000000', offsetY: 1 } : { radius: 0, color: '#00000000', offsetY: 0 })
          .onClick(() => this.setWindowHabit('windows'))
      }
      .padding(this.px(2))
      .borderRadius(this.px(10))
      .backgroundColor('#33FFFFFF')
    }
    .width('100%')
    .padding({ left: this.px(12), right: this.px(6), top: this.px(5), bottom: this.px(5) })
    .borderRadius(this.px(12))
    .backgroundColor('#1AFFFFFF')
  }

  @Builder
  private panelAction(label: string, action: () => void) {
    Column() {
      Text(label)
        .fontSize(this.px(11))
        .fontColor(PANEL_INK)
        .fontFamily(TNT_FONT_FAMILY)
    }
    .height(this.px(32))
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
    .borderRadius(this.px(11))
    .backgroundColor('#0F000000')
    .onClick(action)
  }

  @Builder
  private controlPanel() {
    Column() {
      Scroll() {
        Column({ space: this.px(12) }) {
          Row() {
            Column({ space: this.px(2) }) {
              Text(this.clock)
                .fontSize(this.px(40))
                .fontWeight(FontWeight.Lighter)
                .fontColor(PANEL_INK)
                .fontFamily(TNT_FONT_FAMILY)
              Text(this.date)
                .fontSize(this.px(13))
                .fontWeight(FontWeight.Medium)
                .fontColor(PANEL_INK)
                .fontFamily(TNT_FONT_FAMILY)
            }
            .alignItems(HorizontalAlign.Start)

            Blank()

            Column({ space: this.px(6) }) {
              this.batteryGlyph(this.batteryLevel, this.batteryCharging)
              Text(`${this.batteryLevel}%`)
                .fontSize(this.px(11))
                .fontColor(PANEL_MUTED)
            }
            .alignItems(HorizontalAlign.End)
          }
          .width('100%')
          .margin({ top: this.px(4) })

          this.monthCalendar()

          this.controlToggleMatrix()

          Row({ space: this.px(8) }) {
            this.panelSlider('brightness', '亮度')
            this.panelSlider('volume', '声音')
          }
          .width('100%')

          this.controlNotifications()

          Row({ space: this.px(8) }) {
            this.panelAction('截屏', () => {
              this.controlOpen = false;
              this.captureScreen();
            })
            this.panelAction('壁纸', () => {
              this.controlOpen = false;
              this.openWallpaperLibrary();
            })
            this.panelAction('收起', () => {
              this.controlOpen = false;
            })
          }
          .width('100%')
          .margin({ bottom: this.px(4) })
        }
        .width('100%')
      }
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
      .layoutWeight(1)
    }
    .width(this.px(368))
    .height('100%')
    .padding(this.px(16))
    .borderRadius(this.px(22))
    .backgroundColor(GLASS_BG)
    .backdropBlur(24)
    .border({ width: 1, color: '#66FFFFFF' })
    .shadow({ radius: this.px(36), color: '#66000000', offsetX: this.px(-8), offsetY: this.px(14) })
  }

  private calendarCells(): number[] {
    const now = new Date();
    const first = new Date(now.getFullYear(), now.getMonth(), 1);
    const offset = (first.getDay() + 6) % 7;
    const days = new Date(now.getFullYear(), now.getMonth() + 1, 0).getDate();
    const cells: number[] = [];
    for (let i = 0; i < offset; i++) {
      cells.push(0);
    }
    for (let d = 1; d <= days; d++) {
      cells.push(d);
    }
    while (cells.length % 7 !== 0) {
      cells.push(0);
    }
    return cells;
  }

  private calendarWeeks(): number[][] {
    const cells = this.calendarCells();
    const weeks: number[][] = [];
    for (let i = 0; i < cells.length; i += 7) {
      weeks.push(cells.slice(i, i + 7));
    }
    return weeks;
  }

  @Builder
  private monthCalendar() {
    Column({ space: this.px(4) }) {
      Row() {
        Text(`${new Date().getFullYear()}年${new Date().getMonth() + 1}月`)
          .fontSize(this.px(11))
          .fontColor(PANEL_INK)
          .fontFamily(TNT_FONT_FAMILY)
        Blank()
        Text(['周日', '周一', '周二', '周三', '周四', '周五', '周六'][new Date().getDay()])
          .fontSize(this.px(12))
          .fontWeight(FontWeight.Medium)
          .fontColor(PANEL_INK)
      }
      .width('100%')

      Row() {
        ForEach(['一', '二', '三', '四', '五', '六', '日'], (label: string) => {
          Text(label)
            .fontSize(this.px(10))
            .fontColor(PANEL_MUTED)
            .textAlign(TextAlign.Center)
            .width('14%')
        }, (label: string) => label)
      }
      .width('100%')

      ForEach(this.calendarWeeks(), (week: number[], weekIndex: number) => {
        Row() {
          ForEach(week, (day: number) => {
            Column() {
              if (day > 0) {
                Text(`${day}`)
                  .fontSize(this.px(10))
                  .fontColor(day === new Date().getDate() ? PANEL_INK : PANEL_MUTED)
                  .fontFamily(TNT_FONT_FAMILY)
                  .textAlign(TextAlign.Center)
                  .width(this.px(26))
                  .height(this.px(26))
                  .borderRadius(this.px(13))
                  .backgroundColor(day === new Date().getDate() ? '#3D7BF7' : Color.Transparent)
              }
            }
            .width('14%')
            .height(this.px(28))
            .justifyContent(FlexAlign.Center)
          }, (day: number, dayIndex: number) => `${weekIndex}-${dayIndex}-${day}`)
        }
        .width('100%')
      }, (week: number[], weekIndex: number) => `week-${weekIndex}-${week.join(',')}`)
    }
    .width('100%')
    .padding(this.px(11))
    .borderRadius(this.px(14))
    .backgroundColor('#0F000000')
  }

  private secondToggleValue(key: string): boolean {
    if (key === 'airplane') {
      return this.airplaneOn;
    } else if (key === 'net') {
      return this.netOn;
    } else if (key === 'awake') {
      return this.keepAwakeOn;
    } else if (key === 'eye') {
      return this.eyeCareOn;
    } else if (key === 'blue') {
      return this.blueFilterOn;
    } else if (key === 'vpn') {
      return this.vpnOn;
    } else if (key === 'hotspot') {
      return this.hotspotOn;
    } else if (key === 'bt') {
      return this.btOn;
    } else if (key === 'location') {
      return this.locationOn;
    } else if (key === 'caption') {
      return this.subtitleOn;
    } else if (key === 'read') {
      return this.readModeOn;
    } else if (key === 'mute') {
      return this.muteOn;
    } else if (key === 'dark') {
      return this.darkOn;
    } else if (key === 'airdrop') {
      return this.airdropOn;
    }
    return false;
  }

  private tapSecondToggle(key: string): void {
    if (key === 'airplane') {
      this.airplaneOn = !this.airplaneOn;
      if (this.airplaneOn) {
        this.netOn = false;
      }
      this.notify(this.airplaneOn ? '飞行模式已开启' : '飞行模式已关闭');
    } else if (key === 'awake') {
      this.keepAwakeOn = !this.keepAwakeOn;
      this.notify(this.keepAwakeOn ? '屏幕常亮已开启' : '屏幕常亮已关闭');
    } else if (key === 'eye') {
      this.eyeCareOn = !this.eyeCareOn;
      this.notify(this.eyeCareOn ? '夜间护眼已开启' : '夜间护眼已关闭');
    } else if (key === 'blue') {
      this.blueFilterOn = !this.blueFilterOn;
      this.notify(this.blueFilterOn ? '蓝光过滤已开启' : '蓝光过滤已关闭');
    } else if (key === 'vpn') {
      this.vpnOn = !this.vpnOn;
      this.notify(this.vpnOn ? 'VPN 已开启（演示开关，未接入隧道）' : 'VPN 已关闭');
    } else if (key === 'hotspot') {
      this.hotspotOn = !this.hotspotOn;
      this.notify(this.hotspotOn ? '个人热点已开启（演示开关）' : '个人热点已关闭');
    } else if (key === 'location') {
      this.locationOn = !this.locationOn;
      this.notify(this.locationOn ? '定位服务已开启' : '定位服务已关闭');
    } else if (key === 'caption') {
      this.subtitleOn = !this.subtitleOn;
      this.notify(this.subtitleOn ? '实时字幕依赖系统语音服务，当前仅记录开关状态' : '实时字幕已关闭');
    } else if (key === 'read') {
      this.readModeOn = !this.readModeOn;
      this.notify(this.readModeOn ? '阅读模式已开启' : '阅读模式已关闭');
    } else if (key === 'mute') {
      this.muteOn = !this.muteOn;
      this.notify(this.muteOn ? '已静音' : '已取消静音');
    } else if (key === 'dark') {
      this.toggleDark();
      return;
    } else if (key === 'airdrop') {
      this.airdropOn = !this.airdropOn;
      this.notify(this.airdropOn ? '隔空投送已开启，正在局域网内发现设备' : '隔空投送已关闭');
    } else if (key === 'net') {
      this.netOn = !this.netOn;
      this.notify(this.netOn ? '无线 TNT 已开启' : '无线 TNT 已关闭');
    } else if (key === 'bt') {
      this.btOn = !this.btOn;
      this.notify(this.btOn ? '蓝牙已开启' : '蓝牙已关闭');
    }
    this.persistControl();
  }

  @Builder
  private controlMatrixTile(key: string, label: string) {
    Column({ space: this.px(7) }) {
      Stack() {
        Column()
          .width('100%')
          .height('100%')
          .borderRadius(this.px(16))
          .backgroundColor(this.secondToggleValue(key) ? (key === 'dark' ? '#4A4E55' : '#2E4A6E') : '#0F000000')
        this.controlGlyphShape(key, this.secondToggleValue(key) ? (key === 'dark' ? PANEL_INK : '#7FB0FF') : PANEL_MUTED)
      }
      .width('100%')
      .height(this.px(52))

      Text(label)
        .fontSize(this.px(9))
        .fontColor(this.secondToggleValue(key) ? PANEL_INK : PANEL_MUTED)
        .fontFamily(TNT_FONT_FAMILY)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('23.5%')
    .onClick(() => {
      if (key === 'shot') {
        this.controlOpen = false;
        this.captureScreen();
      } else if (key === 'record') {
        this.controlOpen = false;
        this.startCapsuleRecording();
      } else {
        this.tapSecondToggle(key);
      }
    })
  }

  @Builder
  private controlToggleMatrix() {
    Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
      ForEach(CONTROL_TILES, (tile: string[]) => {
        this.controlMatrixTile(tile[0], tile[1])
      }, (tile: string[]) => tile[0])
    }
    .width('100%')
    .padding({ bottom: this.px(10) })
  }

  @Builder
  private controlNotifications() {
    Column({ space: this.px(8) }) {
      Row() {
        Text('通知')
          .fontSize(this.px(12))
          .fontColor(PANEL_INK)
          .fontWeight(FontWeight.Medium)
          .fontFamily(TNT_FONT_FAMILY)
        Blank()
        Text(`${this.filteredNotes().length} 条`)
          .fontSize(this.px(9))
          .fontColor(PANEL_FAINT)
      }
      .width('100%')

      if (this.filteredNotes().length === 0) {
        Text('暂无新通知')
          .fontSize(this.px(10))
          .fontColor(PANEL_FAINT)
          .width('100%')
          .padding({ top: this.px(6), bottom: this.px(6) })
      } else {
        ForEach(this.filteredNotes().slice(0, 3), (note: QuickNote) => {
          Column({ space: this.px(3) }) {
            Row({ space: this.px(6) }) {
              Circle()
                .width(this.px(6))
                .height(this.px(6))
                .fill('#3D7BF7')
              Text('闪念胶囊')
                .fontSize(this.px(9))
                .fontColor(PANEL_MUTED)
              Blank()
              Text(this.noteTime(note.updatedAt || note.createdAt))
                .fontSize(this.px(8))
                .fontColor(PANEL_FAINT)
            }
            .width('100%')
            Text(note.text)
              .fontSize(this.px(10))
              .fontColor(PANEL_INK)
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
          }
          .width('100%')
          .padding(this.px(9))
          .borderRadius(this.px(11))
          .backgroundColor('#0F000000')
          .alignItems(HorizontalAlign.Start)
        }, (note: QuickNote) => `${note.id}-${note.updatedAt || note.createdAt}`)
      }
    }
    .width('100%')
    .padding(this.px(12))
    .borderRadius(this.px(14))
    .backgroundColor('#12FFFFFF')
    .alignItems(HorizontalAlign.Start)
  }

  private dockApps(): DesktopApp[] {
    const pinned = this.pinnedApps().slice(0, TNT_DOCK_COUNT);
    if (pinned.length >= TNT_DOCK_COUNT) {
      return pinned;
    }
    const chosen: DesktopApp[] = pinned.slice();
    for (const app of this.apps) {
      if (chosen.length >= TNT_DOCK_COUNT) {
        break;
      }
      if (app.bundleName === 'com.ohos.settings') {
        continue;
      }
      if (!chosen.some((c: DesktopApp) => c.key === app.key)) {
        chosen.push(app);
      }
    }
    return chosen;
  }

  @Builder
  private desktopView() {
    Column()
      .width('100%')
      .height('100%')
      .gesture(PanGesture({ direction: PanDirection.Vertical })
        .onActionEnd((event: GestureEvent) => {
          if (event.offsetY < -this.px(70)) {
            this.openApps();
          }
        }))

    if (this.loadError) {
      Text(this.loadError)
        .fontSize(this.labelSize())
        .fontColor('#FFB4A8')
        .fontFamily(TNT_FONT_FAMILY)
        .shadow({ radius: 6, color: '#88000000', offsetX: 0, offsetY: 1 })
        .position({ x: this.compact() ? 24 : 96, y: this.screenHeight - 170 })
    }
  }

  private rowIndexes(count: number, cols: number): number[] {
    const rows: number[] = [];
    const total = Math.ceil(count / cols);
    for (let i = 0; i < total; i++) {
      rows.push(i);
    }
    return rows;
  }

  private rowSlice(items: DesktopApp[], row: number, cols: number): DesktopApp[] {
    const start = row * cols;
    return items.slice(start, start + cols);
  }

  private fmRowSlice(items: DesktopFileEntry[], row: number, cols: number): DesktopFileEntry[] {
    const start = row * cols;
    return items.slice(start, start + cols);
  }

  private drawerApps(): DesktopApp[] {
    return this.apps;
  }

  private drawerBoards(): number {
    return Math.max(1, Math.ceil(this.drawerApps().length / 60));
  }

  private drawerCardApps(card: number): DesktopApp[] {
    const board = this.drawerApps().slice(this.drawerBoard * 60, this.drawerBoard * 60 + 60);
    const count = board.length;
    const start = Math.floor(count * card / 3);
    const end = Math.floor(count * (card + 1) / 3);
    return board.slice(start, Math.min(end, start + 20));
  }

  private launchByName(name: string): void {
    let target: DesktopApp | undefined = this.apps.find((appItem: DesktopApp) => appItem.name.trim() === name);
    if (target === undefined) {
      target = this.apps.find((appItem: DesktopApp) => appItem.name.indexOf(name) >= 0);
    }
    if (target !== undefined) {
      this.launch(target);
    } else {
      this.notify(`未找到「${name}」`);
    }
  }

  @Builder
  private drawerQuick(file: string, name: string) {
    Column() {
      Image($rawfile(file))
        .width(this.px(34))
        .height(this.px(34))
        .objectFit(ImageFit.Contain)
    }
    .width(this.px(54))
    .height(this.px(54))
    .borderRadius(this.px(27))
    .backgroundColor('#21FFFFFF')
    .border({ width: 1, color: '#2EFFFFFF' })
    .justifyContent(FlexAlign.Center)
    .onClick(() => this.launchByName(name))
  }

  @Builder
  private drawerPencil() {
    Stack() {
      Column()
        .width(this.px(2.5))
        .height(this.px(14))
        .borderRadius(this.px(1.2))
        .backgroundColor('#EDEDED')
        .rotate({ angle: 45 })
      Column()
        .width(this.px(2.5))
        .height(this.px(2.5))
        .backgroundColor('#AFAFAF')
        .rotate({ angle: 45 })
        .position({ x: this.px(5), y: this.px(15) })
    }
    .width(this.px(22))
    .height(this.px(22))
    .onClick(() => this.notify('编辑模式：长按图标可固定到工作台'))
  }

  private tileHovered(item: DesktopApp): boolean {
    return this.tileHoverKey === `tile-${item.key}`;
  }

  private tilePressed(item: DesktopApp): boolean {
    return this.tilePressKey === `tile-${item.key}`;
  }

  @Builder
  private drawerTile(item: DesktopApp) {
    Column() {
      Column() {
        this.appIcon(item, this.px(62))
      }
      .width(this.px(72))
      .height(this.px(72))
      .justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
      .shadow({
        radius: this.tileHovered(item) || this.tilePressed(item) ? this.px(13) : this.px(4),
        color: this.tileHovered(item) ? '#40000000' : (this.tilePressed(item) ? '#33000000' : '#00000000'),
        offsetX: 0,
        offsetY: this.px(4)
      })
      Text(item.name)
        .fontSize(this.px(12.5))
        .fontColor('#F7F7F7')
        .fontFamily(TNT_FONT_FAMILY)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .constraintSize({ maxWidth: this.px(120) })
        .textAlign(TextAlign.Center)
        .margin({ top: this.px(4) })
    }
    .width(this.px(128))
    .height(this.px(116))
    .justifyContent(FlexAlign.Start)
    .scale({
      x: this.tilePressed(item) ? 0.94 : (this.tileHovered(item) ? 1.03 : 1),
      y: this.tilePressed(item) ? 0.94 : (this.tileHovered(item) ? 1.03 : 1)
    })
    .animation({ duration: 120, curve: Curve.EaseOut })
    .onHover((isHover: boolean) => {
      const key = `tile-${item.key}`;
      if (isHover) {
        this.tileHoverKey = key;
      } else if (this.tileHoverKey === key) {
        this.tileHoverKey = '';
      }
    })
    .onTouch((event: TouchEvent) => {
      const key = `tile-${item.key}`;
      if (event.type === TouchType.Down) {
        this.tilePressKey = key;
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        if (this.tilePressKey === key) {
          this.tilePressKey = '';
        }
      }
    })
    .onClick(() => this.launch(item))
    .onMouse((event: MouseEvent) => {
      if (event.button === MouseButton.Right && event.action === MouseAction.Press) {
        this.selected = item;
      }
    })
  }

  @Builder
  private drawerCard(card: number) {
    Column() {
      Row() {
        Blank()
        this.drawerPencil()
      }
      .width('100%')
      .height(this.px(46))
      .padding({ right: this.px(14), top: this.px(10) })

      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(this.drawerCardApps(card), (item: DesktopApp) => {
          this.drawerTile(item)
        }, (item: DesktopApp) => item.key)
      }
      .width(this.px(512))

      Blank()
    }
    .width(this.px(560))
    .height(this.px(760))
    .borderRadius(this.px(22))
    .backgroundColor('#12FFFFFF')
    .backdropBlur(16)
    .border({ width: 1, color: this.cardHoverIndex === card ? '#2EFFFFFF' : '#1AFFFFFF' })
    .shadow({
      radius: this.cardHoverIndex === card ? this.px(30) : this.px(24),
      color: this.cardHoverIndex === card ? '#33000000' : '#26000000',
      offsetX: 0,
      offsetY: this.px(this.cardHoverIndex === card ? 10 : 8)
    })
    .animation({ duration: 200, curve: Curve.EaseOut })
    .alignItems(HorizontalAlign.Center)
    .onHover((isHover: boolean) => {
      if (isHover) {
        this.cardHoverIndex = card;
      } else if (this.cardHoverIndex === card) {
        this.cardHoverIndex = -1;
      }
    })
  }

  @Builder
  private appsView() {
    Stack({ alignContent: Alignment.Top }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#4A06110C')
        .hitTestBehavior(HitTestMode.Transparent)

      Row() {
        Column() {
          Image($rawfile('sa-settings.png'))
            .width(this.px(22))
            .height(this.px(22))
            .objectFit(ImageFit.Contain)
        }
        .width(this.px(44))
        .height(this.px(44))
        .borderRadius(this.px(22))
        .backgroundColor('#40000000')
        .border({ width: 1, color: '#26FFFFFF' })
        .justifyContent(FlexAlign.Center)
        .onClick(() => this.launchByName('设置'))

        Blank()

        Row({ space: this.px(16) }) {
          this.drawerQuick('sa-phone.png', '通话')
          this.drawerQuick('sa-mms.png', '信息')
          this.drawerQuick('sa-browser.png', '浏览器')
          this.drawerQuick('sa-settings.png', '设置')
        }
      }
      .width('100%')
      .padding({ left: this.px(44), right: this.px(44) })
      .margin({ top: this.px(26) })

      Column() {
        Row({ space: this.px(26) }) {
          this.drawerCard(0)
          this.drawerCard(1)
          this.drawerCard(2)
        }
        .justifyContent(FlexAlign.Center)
        .width('100%')

        Row({ space: this.px(9) }) {
          ForEach(this.rowIndexes(this.drawerBoards(), 1), (index: number) => {
            Column()
              .width(this.px(7))
              .height(this.px(7))
              .borderRadius(this.px(3.5))
              .backgroundColor(index === this.drawerBoard ? '#F2F2F2' : '#59FFFFFF')
              .onClick(() => {
                this.drawerBoard = index;
              })
          }, (index: number) => `dot-${index}`)
        }
        .margin({ top: this.px(18) })
        .justifyContent(FlexAlign.Center)
      }
      .width('100%')
      .margin({ top: this.px(112) })
      .alignItems(HorizontalAlign.Center)
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  private overviewTile(shot: OverviewShot, index: number) {
    Stack({ alignContent: Alignment.TopEnd }) {
      Column() {
        if (shot.pixel !== undefined) {
          Image(shot.pixel as image.PixelMap)
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Cover)
            .draggable(false)
        } else if (this.overviewApp(shot) !== undefined) {
          this.appIcon(this.overviewApp(shot) as DesktopApp, this.px(64))
        } else {
          Text(shot.label)
            .fontSize(this.px(12))
            .fontColor('#D8D8D8')
        }
      }
      .width(this.overviewTileWidth(shot))
      .height(this.overviewTileHeight())
      .borderRadius(this.px(10))
      .clip(true)
      .backgroundColor('#1A1E24')
      .border({ width: 1, color: '#33FFFFFF' })
      .shadow({ radius: this.px(18), color: '#66000000', offsetX: 0, offsetY: this.px(8) })
      .justifyContent(FlexAlign.Center)
      .onClick(() => {
        this.focusOverviewMission(shot.missionId);
      })

      if (shot.closable) {
        Column() {
          Text('×')
            .fontSize(this.px(14))
            .fontColor('#F2F2F2')
            .fontWeight(FontWeight.Medium)
        }
        .width(this.px(28))
        .height(this.px(28))
        .borderRadius(this.px(14))
        .backgroundColor('#73000000')
        .border({ width: 1, color: '#40FFFFFF' })
        .justifyContent(FlexAlign.Center)
        .margin({ top: this.px(8), right: this.px(8) })
        .transition(r3Fade())
        .onClick(() => {
          this.dismissOverviewMission(shot.missionId);
        })
      }
    }
    .width(this.overviewTileWidth(shot))
    .height(this.overviewTileHeight())
    .margin({ right: this.px(18), bottom: this.px(18) })
    .transition(TransitionEffect.opacity(0)
      .combine(TransitionEffect.scale({ x: 0.9, y: 0.9 }))
      .combine(TransitionEffect.translate({ y: this.px(26) }))
      .animation({ duration: 300, delay: Math.min(index, 8) * 34, curve: R3_SPRING }))
  }

  @Builder
  private overviewView() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#5E07110C')
        .transition(r3Fade())
        .onClick(() => {
          this.closeOverview();
        })

      Column() {
        if (this.overviewShots.length === 0) {
          Column() {
            if (this.overviewLoading) {
              Text('正在展开窗口…')
                .fontSize(this.px(14))
                .fontColor('#D9D9D9')
            } else {
              Text('没有运行中的任务')
                .fontSize(this.px(17))
                .fontColor('#F2F2F2')
              Text('在底栏打开应用后，这里会平铺显示全部窗口')
                .fontSize(this.px(11))
                .fontColor('#9EA3A7')
                .margin({ top: this.px(8) })
            }
          }
          .transition(r3Fade())
        } else {
          Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Center, alignItems: ItemAlign.Center, alignContent: FlexAlign.Center }) {
            ForEach(this.overviewShots, (shot: OverviewShot, index: number) => {
              this.overviewTile(shot, index)
            }, (shot: OverviewShot) => `ov-${shot.missionId}`)
          }
          .width('100%')
        }
      }
      .width('84%')
      .padding({ top: this.px(24), bottom: this.px(24), left: this.px(24), right: this.px(24) })
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Center)
    }
    .width('100%')
    .height('100%')
    .transition(r3Fade())
  }

  @Builder
  private schedulerCard(entry: DesktopRecent, index: number) {
    Column() {
      Row() {
        this.appIcon(entry.app, 58)
        Column() {
          Text(entry.app.name)
            .fontSize(16)
            .fontColor(PANEL_INK)
            .fontWeight(FontWeight.Medium)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.taskTime(entry.task))
            .fontSize(10)
            .fontColor(PANEL_FAINT)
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
        .fontColor(PANEL_INK)
        .backgroundColor('#12FFFFFF')
        .borderRadius(9)
        .height(30)
        .padding({ left: 8, right: 8 })
        Button(entry.task.missionId === undefined ? '移除' :
          ((entry.task.locked || entry.task.unclearable) ? '不可结束' : '结束'))
          .onClick(() => { this.closeTask(entry.task); })
        .enabled(entry.task.locked !== true && entry.task.unclearable !== true)
        .fontSize(10)
        .fontColor(PANEL_MUTED)
        .backgroundColor('#08000000')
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
    .backgroundColor('#09FFFFFF')
    .border({ width: 1, color: index === 0 ? '#70C92A32' : PANEL_LINE })
    .margin({ right: 12 })
  }

  @Builder
  private tasksView() {
    Scroll() {
      Column() {
        Row() {
          Column() {
            Row() {
              Text('任务管理器')
                .fontSize(31)
                .fontColor(PANEL_INK)
                .fontWeight(FontWeight.Lighter)
              Text('最近任务')
                .fontSize(14)
                .fontColor(ACCENT)
                .margin({ left: 12, top: 12 })
            }
            Text('查看运行中的任务，点按切回前台或结束后台任务')
              .fontSize(12)
              .fontColor(PANEL_MUTED)
              .margin({ top: 8 })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
        }
        .width('100%')

        Row() {
          Text('原生最近任务')
            .fontSize(12)
            .fontColor(PANEL_MUTED)
          Blank()
          Text('刷新')
            .fontSize(11)
            .fontColor(PANEL_FAINT)
            .onClick(() => this.refreshMissions())
        }
        .width('100%')
        .margin({ top: 23, bottom: 11 })

        if (this.recentEntries().length === 0) {
          Column() {
            Text('还没有运行中的任务')
              .fontSize(15)
              .fontColor(PANEL_INK)
            Text('打开一个应用后，它会自动出现在这里')
              .fontSize(11)
              .fontColor(PANEL_FAINT)
              .margin({ top: 8 })
          }
          .width('100%')
          .height(144)
          .justifyContent(FlexAlign.Center)
          .borderRadius(17)
          .backgroundColor('#06000000')
          .border({ width: 1, color: PANEL_LINE })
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
          .color(PANEL_LINE)
          .margin({ top: 14, bottom: 13 })

        Row() {
          Text('常用应用')
            .fontSize(12)
            .fontColor(PANEL_MUTED)
          Blank()
          Text('点击直接启动')
            .fontSize(10)
            .fontColor(PANEL_FAINT)
        }
        .width('100%')
        .margin({ bottom: 6 })

        if (this.pinnedApps().length === 0) {
          Text('在应用列表中右键固定常用应用')
            .fontSize(12)
            .fontColor(PANEL_FAINT)
            .margin({ top: 26 })
        } else {
          Column() {
            ForEach(this.rowIndexes(this.pinnedApps().slice(0, 8).length, this.compact() ? 4 : 8), (row: number) => {
              Row() {
                ForEach(this.rowSlice(this.pinnedApps().slice(0, 8), row, this.compact() ? 4 : 8), (item: DesktopApp) => {
                  this.appTile(item)
                }, (item: DesktopApp) => item.key)
              }
              .width('100%')
              .height(this.px(TNT_CELL_H))
              .alignItems(VerticalAlign.Top)
            }, (row: number) => `${row}`)
          }
          .width('100%')
        }

        Blank()

        Row() {
          Text('HOME 返回工作台')
            .fontSize(10)
            .fontColor(PANEL_FAINT)
          Blank()
          Text('锁定任务不会被结束')
            .fontSize(10)
            .fontColor(PANEL_FAINT)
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
    .backgroundColor(GLASS_BG)
    .backdropBlur(24)
    .border({ width: 1, color: '#66FFFFFF' })
    .shadow({ radius: 28, color: '#66000000', offsetX: 0, offsetY: 14 })
  }

  @Builder
  private sysGlyph(kind: string, color: string, size: number) {
    Stack() {
      Stack() {
        if (kind === 'task') {
          Path()
            .commands('M3.4 20 V13 M8.6 20 V8.6 M13.8 20 V11.2 M19 20 V5')
            .stroke(color)
            .strokeWidth(2.4)
            .strokeLineCap(LineCapStyle.Round)
            .fill(Color.Transparent)
        } else if (kind === 'disk') {
          Path()
            .commands('M4 6.4 C4 3.9 20 3.9 20 6.4 V17.6 C20 20.1 4 20.1 4 17.6 Z')
            .stroke(color)
            .strokeWidth(1.7)
            .strokeLineJoin(LineJoinStyle.Round)
            .fill(Color.Transparent)
          Path()
            .commands('M4 6.4 C4 8.9 20 8.9 20 6.4')
            .stroke(color)
            .strokeWidth(1.7)
            .strokeLineCap(LineCapStyle.Round)
            .fill(Color.Transparent)
        } else if (kind === 'device') {
          Path()
            .commands('M7 7 H17 V17 H7 Z')
            .stroke(color)
            .strokeWidth(1.6)
            .strokeLineJoin(LineJoinStyle.Round)
            .fill(Color.Transparent)
          Path()
            .commands('M10 10 H14 V14 H10 Z M9 3.6 V7 M15 3.6 V7 M9 17 V20.4 M15 17 V20.4 M3.6 9 H7 M3.6 15 H7 M17 9 H20.4 M17 15 H20.4')
            .stroke(color)
            .strokeWidth(1.4)
            .fill(Color.Transparent)
        } else if (kind === 'memory') {
          Path()
            .commands('M4 7 H20 V16 H4 Z')
            .stroke(color)
            .strokeWidth(1.6)
            .strokeLineJoin(LineJoinStyle.Round)
            .fill(Color.Transparent)
          Path()
            .commands('M8 7 V16 M12 7 V16 M16 7 V16 M7 16 V19.4 M11 16 V19.4 M15 16 V19.4')
            .stroke(color)
            .strokeWidth(1.3)
            .fill(Color.Transparent)
        } else if (kind === 'display') {
          Path()
            .commands('M3.4 5 H20.6 V15.6 H3.4 Z')
            .stroke(color)
            .strokeWidth(1.6)
            .strokeLineJoin(LineJoinStyle.Round)
            .fill(Color.Transparent)
          Path()
            .commands('M9 20 H15 M12 15.6 V20')
            .stroke(color)
            .strokeWidth(1.6)
            .strokeLineCap(LineCapStyle.Round)
            .fill(Color.Transparent)
        } else if (kind === 'network') {
          Path()
            .commands('M3.4 9.6 A 11.6 11.6 0 0 1 20.6 9.6 M7 13 A 7.2 7.2 0 0 1 17 13 M10.4 16.2 A 2.8 2.8 0 0 1 13.6 16.2')
            .stroke(color)
            .strokeWidth(1.7)
            .strokeLineCap(LineCapStyle.Round)
            .fill(Color.Transparent)
          Circle()
            .width(this.px(2.6))
            .height(this.px(2.6))
            .fill(color)
            .position({ x: this.px(10.7), y: this.px(17.8) })
        } else if (kind === 'computer') {
          Path()
            .commands('M4 5 H20 V14.4 H4 Z M2.6 17.6 H21.4')
            .stroke(color)
            .strokeWidth(1.6)
            .strokeLineCap(LineCapStyle.Round)
            .strokeLineJoin(LineJoinStyle.Round)
            .fill(Color.Transparent)
        } else {
          Circle()
            .width(this.px(5))
            .height(this.px(5))
            .stroke(color)
            .strokeWidth(1.4)
            .fill(Color.Transparent)
            .position({ x: this.px(9.5), y: this.px(9.5) })
          Path()
            .commands('M12 2.6 V5 M12 19 V21.4 M2.6 12 H5 M19 12 H21.4')
            .stroke(color)
            .strokeWidth(1.4)
            .strokeLineCap(LineCapStyle.Round)
            .fill(Color.Transparent)
        }
      }
      .width(this.px(24))
      .height(this.px(24))
      .alignContent(Alignment.TopStart)
      .scale({ x: size / 24, y: size / 24 })
    }
    .width(this.px(size))
    .height(this.px(size))
    .alignContent(Alignment.Center)
  }

  @Builder
  private dockContextMenu() {
    Stack() {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#00000000')
        .onClick(() => { this.dockMenuOpen = false; })
      Column() {
        this.dockMenuItem('disk', '磁盘工具')
        this.dockMenuItem('device', '设备管理器')
        this.dockMenuItem('task', '任务管理器')
      }
      .width(this.px(222))
      .padding(this.px(5))
      .borderRadius(this.px(9))
      .backgroundColor('#4DFFFFFF')
      .backdropBlur(24)
      .border({ width: 1, color: '#B3FFFFFF' })
      .shadow({ radius: 26, color: '#66000000', offsetX: 0, offsetY: 10 })
      .transition(r3Pop())
      .position({ x: this.dockMenuX, y: this.dockMenuY })
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private dockMenuItem(kind: string, label: string) {
    Row({ space: this.px(10) }) {
      this.sysGlyph(kind, WIN_INK, 16)
      Text(label)
        .fontSize(this.px(12.5))
        .fontColor(WIN_INK)
        .fontFamily(TNT_FONT_FAMILY)
      Blank()
    }
    .width('100%')
    .height(this.px(38))
    .padding({ left: this.px(10), right: this.px(10) })
    .borderRadius(this.px(5))
    .onClick(() => {
      if (kind === 'disk') {
        this.openSysTool('disk');
      } else if (kind === 'device') {
        this.openSysTool('device');
      } else {
        this.openSysTool('task');
      }
    })
  }

  private appMenuName(): string {
    const item = this.appMenuApp;
    return item === undefined ? '' : item.name;
  }

  private appMenuPinLabel(): string {
    const item = this.appMenuApp;
    if (item === undefined) {
      return '固定到侧边栏';
    }
    return this.pins.includes(item.bundleName) ? '取消固定' : '固定到侧边栏';
  }

  private appMenuPinned(): boolean {
    const item = this.appMenuApp;
    return item !== undefined && this.pins.includes(item.bundleName);
  }

  @Builder
  private appMenuItem(label: string, action: string, danger: boolean) {
    Row() {
      Text(label)
        .fontSize(this.px(12.5))
        .fontColor(danger ? '#B3261E' : WIN_INK)
        .fontFamily(TNT_FONT_FAMILY)
      Blank()
      if (action === 'pin' && this.appMenuPinned()) {
        Circle()
          .width(this.px(6))
          .height(this.px(6))
          .fill(ACCENT)
      }
    }
    .width('100%')
    .height(this.px(36))
    .padding({ left: this.px(12), right: this.px(12) })
    .borderRadius(this.px(6))
    .onClick(() => {
      const item = this.appMenuApp;
      if (item === undefined) {
        this.appMenuOpen = false;
        return;
      }
      if (action === 'pin') {
        this.togglePinApp(item);
      } else if (action === 'uninstall') {
        void this.uninstallAppFromMenu(item);
      } else {
        this.openInTntWindow(item);
      }
    })
  }

  @Builder
  private appContextMenu() {
    Stack() {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#00000000')
        .onClick(() => { this.appMenuOpen = false; })
      Column() {
        Text(this.appMenuName())
          .fontSize(this.px(10))
          .fontColor(WIN_MUTED)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .padding({ left: this.px(12), right: this.px(12), top: this.px(7), bottom: this.px(5) })
        Column()
          .width('90%')
          .height(1)
          .backgroundColor('#1A0A0C0F')
        this.appMenuItem('以 TNT 窗口模式打开', 'window', false)
        this.appMenuItem(this.appMenuPinLabel(), 'pin', false)
        this.appMenuItem('卸载', 'uninstall', true)
      }
      .width(this.px(220))
      .padding(this.px(5))
      .borderRadius(this.px(12))
      .backgroundColor('#4DFFFFFF')
      .backdropBlur(30)
      .border({ width: 1, color: '#CCFFFFFF' })
      .shadow({ radius: 30, color: '#66000000', offsetX: 0, offsetY: 12 })
      .transition(r3Pop())
      .position({ x: this.appMenuX, y: this.appMenuY })
      .hitTestBehavior(HitTestMode.Default)
    }
    .width('100%')
    .height('100%')
  }

  private smHeaderTitle(): string {
    if (this.smApp === 'files') {
      return this.fmSelected === 'root' ? '文件管理' : this.fmCategoryLabel(this.fmSelected);
    }
    if (this.smApp === 'gallery') {
      return '相册';
    }
    if (this.smApp === 'handshaker') {
      return 'HandShaker';
    }
    if (this.smApp === 'mms') {
      return this.mmsThread >= 0 ? this.mmsThreads[this.mmsThread].name : '信息';
    }
    if (this.smApp === 'contacts') {
      return this.ctSel !== '' ? this.ctSel : '联系人';
    }
    if (this.smApp === 'notes') {
      return '便签';
    }
    if (this.smApp === 'mail') {
      return '邮件';
    }
    if (this.smApp === 'camera') {
      return '相机';
    }
    if (this.smApp === 'music') {
      return '音乐';
    }
    if (this.smApp === 'calculator') {
      return '计算器';
    }
    if (this.smApp === 'clock') {
      return '时钟';
    }
    if (this.smApp === 'weather') {
      return '天气';
    }
    if (this.smApp === 'calendar') {
      return '日历';
    }
    if (this.smApp === 'recorder') {
      return '录音机';
    }
    if (this.smApp === 'browser') {
      return '浏览器';
    }
    if (this.smApp === 'video') {
      return '视频';
    }
    return this.smApp === 'settings'
      ? (this.smPage === 'root' ? '设置' : this.smPageTitle())
      : '电话';
  }

  private smHeaderBack(): string {
    if (this.smApp === 'files' && this.fmSelected !== 'root') {
      return '文件管理';
    }
    if (this.smApp === 'mms' && this.mmsThread >= 0) {
      return '信息';
    }
    if (this.smApp === 'contacts' && this.ctSel !== '') {
      return '联系人';
    }
    if (this.smApp === 'notes' && this.ntSel >= 0) {
      return '便签';
    }
    if (this.smApp === 'mail' && this.mailSel >= 0) {
      return '收件箱';
    }
    if (this.smApp === 'music' && this.muScreen) {
      return '音乐';
    }
    return this.smApp === 'settings' && this.smPage !== 'root' ? '设置' : '';
  }

  @Builder
  private smTopBar() {
    Stack({ alignContent: Alignment.Center }) {
      Text(this.smHeaderTitle())
        .fontSize(this.px(17))
        .fontWeight(FontWeight.Medium)
        .fontColor('#E6000000')
        .fontFamily(TNT_FONT_FAMILY)
        .maxLines(1)

      Row() {
        Row({ space: this.px(2) }) {
          if (this.smHeaderBack() !== '') {
            Text('‹')
              .fontSize(this.px(26))
              .fontColor(SM_INK)
              .fontFamily(TNT_FONT_FAMILY)
            Text(this.smHeaderBack())
              .fontSize(this.px(12))
              .fontColor(SM_SUB)
              .fontFamily(TNT_FONT_FAMILY)
          }
        }
        .height(this.px(48))
        .padding({ left: this.px(10), right: this.px(10) })
        .onClick(() => {
          if (this.smHeaderBack() !== '') {
            if (this.smApp === 'files') {
              this.fmSelected = 'root';
            } else if (this.smApp === 'mms') {
              this.mmsThread = -1;
            } else if (this.smApp === 'contacts') {
              this.ctSel = '';
            } else if (this.smApp === 'notes') {
              this.closeNoteEditor();
            } else if (this.smApp === 'mail') {
              this.mailSel = -1;
            } else if (this.smApp === 'music') {
              this.muScreen = false;
            } else {
              this.smPage = 'root';
            }
          }
        })

        Blank()

        if (this.smApp === 'settings' && this.smPage === 'root') {
          Image($rawfile('sm-gi-search.png'))
            .width(this.px(18))
            .height(this.px(18))
            .objectFit(ImageFit.Contain)
            .margin({ right: this.px(8) })
            .onClick(() => this.notify('设置搜索尚未接入'))
        }
        if (this.smApp === 'notes' && this.ntSel < 0) {
          Image($rawfile('ic_shortcut_create_note.png'))
            .width(this.px(20))
            .height(this.px(20))
            .objectFit(ImageFit.Contain)
            .margin({ right: this.px(10) })
            .onClick(() => this.addNote())
        }

        Text('×')
          .fontSize(this.px(24))
          .fontColor(SM_SUB)
          .fontFamily(TNT_FONT_FAMILY)
          .width(this.px(48))
          .height(this.px(48))
          .textAlign(TextAlign.Center)
          .onClick(() => this.closeSmartisan())
      }
      .width('100%')
      .height(this.px(48))
    }
    .width('100%')
    .height(this.px(48))
    .backgroundColor(SM_BG)
  }

  @Builder
  private smSectionTitle(title: string) {
    Text(title)
      .fontSize(this.px(11.5))
      .fontColor(SM_SUB)
      .fontFamily(TNT_FONT_FAMILY)
      .width('100%')
      .padding({ left: this.px(12), top: this.px(2), bottom: this.px(6) })
  }

  private smRowSub(key: string): string {
    switch (key) {
      case 'wlan': return this.netOn ? '已开启' : '已关闭';
      case 'bt': return this.btOn ? '已开启' : '已关闭';
      case 'mobile': return '未安装 SIM 卡';
      case 'hotspot': return this.hotspotOn ? '已开启' : '已关闭';
      case 'display': return `亮度 ${Math.round(this.brightnessVal)}%`;
      case 'sound': return this.muteOn ? '已静音' : `音量 ${Math.round(this.volumeVal)}%`;
      case 'storage': return this.smStorageSub();
      case 'battery': return `${this.batteryLevel}%${this.batteryCharging ? ' · 已连接电源' : ''}`;
      case 'apps': return `${this.apps.length} 个应用`;
      case 'language': return '简体中文';
      case 'datetime': return this.clock;
      case 'about': return 'Revolution III · 3.0.11';
      default: return '';
    }
  }

  @Builder
  private smNavRow(icon: string, title: string, page: string, last: boolean) {
    Column() {
      Row({ space: this.px(12) }) {
        if (icon !== '') {
          Image($rawfile(icon))
            .width(this.px(SM_ICON))
            .height(this.px(SM_ICON))
            .objectFit(ImageFit.Contain)
        }
        Column({ space: this.px(2) }) {
          Text(title)
            .fontSize(this.px(13))
            .fontColor(SM_INK)
            .fontFamily(TNT_FONT_FAMILY)
            .maxLines(1)
          if (this.smRowSub(page) !== '') {
            Text(this.smRowSub(page))
              .fontSize(this.px(10))
              .fontColor(SM_SUB)
              .fontFamily(TNT_FONT_FAMILY)
              .maxLines(1)
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Image($rawfile('sm-gi-arrow.png'))
          .width(this.px(10))
          .height(this.px(13))
          .objectFit(ImageFit.Contain)
      }
      .width('100%')
      .height(this.px(SM_ROW_H))
      .padding({ left: this.px(16), right: this.px(14) })

      if (!last) {
        Column()
          .width('100%')
          .height(1)
          .backgroundColor(SM_LINE)
          .margin({ left: this.px(16) })
      }
    }
    .width('100%')
    .onClick(() => {
      if (page === '') {
        this.notify('该设置项尚未接入系统服务');
      } else {
        this.smPage = page;
      }
    })
  }

  @Builder
  private smToggleRow(icon: string, title: string, key: string, last: boolean) {
    Column() {
      Row({ space: this.px(12) }) {
        if (icon !== '') {
          Image($rawfile(icon))
            .width(this.px(SM_ICON))
            .height(this.px(SM_ICON))
            .objectFit(ImageFit.Contain)
        }
        Column({ space: this.px(2) }) {
          Text(title)
            .fontSize(this.px(13))
            .fontColor(SM_INK)
            .fontFamily(TNT_FONT_FAMILY)
          if (this.smRowSub(key) !== '') {
            Text(this.smRowSub(key))
              .fontSize(this.px(10))
              .fontColor(SM_SUB)
              .fontFamily(TNT_FONT_FAMILY)
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Stack({ alignContent: this.secondToggleValue(key) ? Alignment.End : Alignment.Start }) {
          Row()
            .width(this.px(40))
            .height(this.px(24))
            .borderRadius(this.px(12))
            .backgroundColor('#FFFFFF')
            .border({ width: 1, color: '#1A000000' })
            .shadow({ radius: 3, color: '#1F000000', offsetX: 0, offsetY: 1 })
          Column()
            .width(this.px(20))
            .height(this.px(20))
            .borderRadius(this.px(10))
            .backgroundColor(this.secondToggleValue(key) ? SM_BLUE : '#E8E8E9')
            .margin(this.px(2))
            .shadow({ radius: 2, color: '#33000000', offsetX: 0, offsetY: 1 })
        }
        .width(this.px(40))
        .height(this.px(24))
      }
      .width('100%')
      .height(this.px(SM_ROW_H))
      .padding({ left: this.px(16), right: this.px(16) })

      if (!last) {
        Column()
          .width('100%')
          .height(1)
          .backgroundColor(SM_LINE)
          .margin({ left: this.px(16) })
      }
    }
    .width('100%')
    .onClick(() => this.tapSecondToggle(key))
  }

  @Builder
  private smInfoRow(title: string, sub: string, last: boolean) {
    Column() {
      Row({ space: this.px(10) }) {
        Text(title)
          .fontSize(this.px(13))
          .fontColor(SM_INK)
          .fontFamily(TNT_FONT_FAMILY)
          .layoutWeight(1)
          .maxLines(1)
        Text(sub)
          .fontSize(this.px(11))
          .fontColor(SM_SUB)
          .fontFamily(TNT_FONT_FAMILY)
          .maxLines(2)
          .textAlign(TextAlign.End)
          .layoutWeight(1)
      }
      .width('100%')
      .constraintSize({ minHeight: this.px(52) })
      .padding({ left: this.px(16), right: this.px(16), top: this.px(8), bottom: this.px(8) })

      if (!last) {
        Column()
          .width('100%')
          .height(1)
          .backgroundColor(SM_LINE)
          .margin({ left: this.px(16) })
      }
    }
    .width('100%')
  }

  @Builder
  private smSliderCard(label: string, key: string, last: boolean) {
    Column({ space: this.px(4) }) {
      Row() {
        Text(label)
          .fontSize(this.px(13))
          .fontColor(SM_INK)
          .fontFamily(TNT_FONT_FAMILY)
        Blank()
        Text(`${Math.round(this.sliderValue(key))}%`)
          .fontSize(this.px(11))
          .fontColor(SM_SUB)
          .fontFamily(TNT_FONT_FAMILY)
      }
      .width('100%')

      Slider({ value: this.sliderValue(key), min: 0, max: 100, style: SliderStyle.InSet })
        .width('100%')
        .selectedColor(SM_ACCENT)
        .trackColor('#1F000000')
        .blockColor('#FFFFFF')
        .trackThickness(this.px(16))
        .onChange((v: number, mode: SliderChangeMode) => {
          if (key === 'volume') {
            this.volumeVal = v;
          } else {
            this.brightnessVal = v;
            this.applyWindowBrightness(v);
          }
          if (mode === SliderChangeMode.End) {
            this.persistControl();
          }
        })
    }
    .width('100%')
    .padding({ left: this.px(16), right: this.px(16), top: this.px(12), bottom: this.px(6) })
    .backgroundColor(SM_CARD)
    .borderRadius(this.px(9))
    .margin({ bottom: this.px(14) })
  }

  private smPageTitle(): string {
    switch (this.smPage) {
      case 'wlan': return 'WLAN';
      case 'bt': return '蓝牙';
      case 'mobile': return '移动网络';
      case 'hotspot': return '个人热点';
      case 'display': return '显示与亮度';
      case 'sound': return '声音与振动';
      case 'storage': return '存储';
      case 'battery': return '电池';
      case 'apps': return '应用管理';
      case 'about': return '关于手机';
      case 'language': return '语言与输入法';
      case 'datetime': return '日期与时间';
      case 'security': return '安全与隐私';
      case 'update': return '系统更新';
      default: return '设置';
    }
  }

  private smStorageSub(): string {
    if (this.sysDisks.length === 0) {
      return '正在读取卷信息';
    }
    const first = this.sysDisks[0];
    return `${this.fmtBytes(first.free)} 可用 · 共 ${this.fmtBytes(first.total)}`;
  }

  @Builder
  private smCardHeader(title: string) {
    this.smSectionTitle(title)
  }

  @Builder
  private smNote(text: string) {
    Text(text)
      .fontSize(this.px(10))
      .fontColor(SM_SUB)
      .fontFamily(TNT_FONT_FAMILY)
      .width('100%')
      .padding({ left: this.px(16), right: this.px(16), top: this.px(4), bottom: this.px(4) })
  }

  @Builder
  private smSettingsRoot() {
    Scroll() {
      Column({ space: this.px(18) }) {
        Column() {
          this.smSectionTitle('网络与连接')
          Column() {
            this.smNavRow('sm-gi-wifi.png', 'WLAN', 'wlan', false)
            this.smNavRow('sm-gi-bluetooth.png', '蓝牙', 'bt', false)
            this.smNavRow('sm-gi-data.png', '移动网络', 'mobile', false)
            this.smNavRow('sm-gi-network.png', '个人热点', 'hotspot', true)
          }
          .width('100%')
          .backgroundColor(SM_CARD)
          .borderRadius(this.px(10))
          .clip(true)
        }
        .width('100%')

        Column() {
          this.smSectionTitle('显示与声音')
          Column() {
            this.smNavRow('sm-gi-display.png', '显示与亮度', 'display', false)
            this.smNavRow('sm-gi-sound.png', '声音与振动', 'sound', false)
            this.smToggleRow('', '深色模式', 'dark', false)
            this.smToggleRow('', '夜间护眼', 'eye', true)
          }
          .width('100%')
          .backgroundColor(SM_CARD)
          .borderRadius(this.px(10))
          .clip(true)
        }
        .width('100%')

        Column() {
          this.smSectionTitle('存储与电池')
          Column() {
            this.smNavRow('', '存储', 'storage', false)
            this.smNavRow('', '电池', 'battery', true)
          }
          .width('100%')
          .backgroundColor(SM_CARD)
          .borderRadius(this.px(10))
          .clip(true)
        }
        .width('100%')

        Column() {
          this.smSectionTitle('系统')
          Column() {
            this.smNavRow('sm-gi-appmanage.png', '应用管理', 'apps', false)
            this.smNavRow('sm-gi-keyboard.png', '语言与输入法', 'language', false)
            this.smNavRow('', '日期与时间', 'datetime', false)
            this.smNavRow('sm-gi-safe.png', '安全与隐私', 'security', false)
            this.smNavRow('sm-gi-update.png', '系统更新', 'update', false)
            this.smNavRow('sm-gi-about.png', '关于手机', 'about', true)
          }
          .width('100%')
          .backgroundColor(SM_CARD)
          .borderRadius(this.px(10))
          .clip(true)
        }
        .width('100%')

        Text('设置的视觉规格取自 SmartisanOS 6.0 设置：60dp 行高 · 灰色线性图标 · 白色圆角分组')
          .fontSize(this.px(9.5))
          .fontColor('#4D000000')
          .fontFamily(TNT_FONT_FAMILY)
          .width('100%')
          .textAlign(TextAlign.Center)
      }
      .width('100%')
      .padding({ left: this.px(12), right: this.px(12), top: this.px(10), bottom: this.px(24) })
    }
    .width('100%')
    .layoutWeight(1)
    .scrollBar(BarState.Off)
    .align(Alignment.Top)
  }

  @Builder
  private smSettingsPage() {
    Scroll() {
      Column({ space: this.px(14) }) {
        if (this.smPage === 'wlan' || this.smPage === 'bt' || this.smPage === 'hotspot') {
          Column() {
            if (this.smPage === 'wlan') {
              this.smToggleRow('sm-gi-wifi.png', 'WLAN', 'net', true)
            } else if (this.smPage === 'bt') {
              this.smToggleRow('sm-gi-bluetooth.png', '蓝牙', 'bt', true)
            } else {
              this.smToggleRow('sm-gi-network.png', '个人热点', 'hotspot', true)
            }
          }
          .width('100%')
          .backgroundColor(SM_CARD)
          .borderRadius(this.px(9))
          .clip(true)

          Column() {
            if (this.smPage === 'wlan') {
              this.smInfoRow('无线 TNT', this.netOn ? '可被同网设备发现' : '已关闭', false)
              this.smInfoRow('当前网络', '未接入 Wi-Fi', true)
            } else if (this.smPage === 'bt') {
              this.smInfoRow('已配对设备', '无', true)
            } else {
              this.smInfoRow('热点名称', 'Revolution III', false)
              this.smInfoRow('连接设备', '0 台', true)
            }
          }
          .width('100%')
          .backgroundColor(SM_CARD)
          .borderRadius(this.px(9))
          .clip(true)

          this.smNote(this.smPage === 'wlan'
            ? '虚拟设备未提供 Wi-Fi 扫描接口，此页与系统开关状态同步。'
            : (this.smPage === 'bt'
              ? '未发现已配对设备；开关状态与系统同步保存。'
              : '个人热点为演示开关，未接入共享网络服务。'))
        } else if (this.smPage === 'mobile') {
          Column() {
            this.smInfoRow('SIM 卡', '未安装', false)
            this.smInfoRow('电话服务', '不可用', false)
            this.smInfoRow('IMEI', '—', true)
          }
          .width('100%')
          .backgroundColor(SM_CARD)
          .borderRadius(this.px(9))
          .clip(true)
          this.smNote('Revolution III 未安装电话模块，无法注册移动网络。')
        } else if (this.smPage === 'display') {
          this.smSliderCard('亮度', 'brightness', false)
          Column() {
            this.smToggleRow('', '深色模式', 'dark', false)
            this.smToggleRow('', '夜间护眼', 'eye', false)
            this.smToggleRow('', '蓝光过滤', 'blue', false)
            this.smToggleRow('', '阅读模式', 'read', true)
          }
          .width('100%')
          .backgroundColor(SM_CARD)
          .borderRadius(this.px(9))
          .clip(true)
          this.smNote('亮度直接作用于系统窗口，滑动后自动保存。')
        } else if (this.smPage === 'sound') {
          this.smSliderCard('音量', 'volume', false)
          Column() {
            this.smToggleRow('', '静音', 'mute', false)
            this.smToggleRow('', '实时字幕', 'caption', true)
          }
          .width('100%')
          .backgroundColor(SM_CARD)
          .borderRadius(this.px(9))
          .clip(true)
          this.smNote('音量与静音状态与系统同步保存。')
        } else if (this.smPage === 'storage') {
          Column() {
            if (this.sysDisks.length === 0) {
              this.smInfoRow('卷信息', '正在读取或不可用', true)
            } else {
              ForEach(this.sysDisks, (disk: SysDisk, index: number) => {
                this.smInfoRow(
                  `${disk.label || disk.mount}`,
                  `${this.fmtBytes(disk.total - disk.free)} 已用 / ${this.fmtBytes(disk.total)}`,
                  index === this.sysDisks.length - 1)
              }, (disk: SysDisk) => `${disk.mount}`)
            }
          }
          .width('100%')
          .backgroundColor(SM_CARD)
          .borderRadius(this.px(9))
          .clip(true)
          Row() {
            Text('数据来自 statvfs')
              .fontSize(this.px(10))
              .fontColor(SM_SUB)
              .fontFamily(TNT_FONT_FAMILY)
            Blank()
            Button('刷新')
              .fontSize(this.px(11))
              .fontColor(SM_INK)
              .height(this.px(28))
              .backgroundColor(SM_CARD)
              .borderRadius(this.px(14))
              .border({ width: 1, color: SM_LINE })
              .onClick(() => this.refreshDisks())
          }
          .width('100%')
          .padding({ left: this.px(16), right: this.px(2) })
        } else if (this.smPage === 'battery') {
          Column({ space: this.px(4) }) {
            Text(`${this.batteryLevel}%`)
              .fontSize(this.px(40))
              .fontWeight(FontWeight.Lighter)
              .fontColor(SM_INK)
              .fontFamily(TNT_FONT_FAMILY)
            Text(this.batteryCharging ? '正在充电' : '电池供电')
              .fontSize(this.px(12))
              .fontColor(SM_SUB)
              .fontFamily(TNT_FONT_FAMILY)
          }
          .width('100%')
          .padding({ top: this.px(18), bottom: this.px(14) })
          .alignItems(HorizontalAlign.Center)

          Column() {
            this.smInfoRow('电源', this.batteryCharging ? '已连接电源' : '未连接电源', false)
            this.smInfoRow('屏幕常亮', this.keepAwakeOn ? '已开启' : '已关闭', true)
          }
          .width('100%')
          .backgroundColor(SM_CARD)
          .borderRadius(this.px(9))
          .clip(true)
          this.smNote('电量数据来自系统电池服务自动刷新。')
        } else if (this.smPage === 'apps') {
          Column() {
            this.smInfoRow('已安装应用', `${this.apps.length} 个`, true)
          }
          .width('100%')
          .backgroundColor(SM_CARD)
          .borderRadius(this.px(9))
          .clip(true)
          Column() {
            ForEach(this.apps.slice(0, 24), (app: DesktopApp, index: number) => {
              this.smInfoRow(app.name, app.system ? '系统' : '用户',
                index === Math.min(this.apps.length, 24) - 1)
            }, (app: DesktopApp) => app.key)
          }
          .width('100%')
          .backgroundColor(SM_CARD)
          .borderRadius(this.px(9))
          .clip(true)
        } else if (this.smPage === 'about') {
          Column() {
            this.smInfoRow('设备名称', 'Revolution III', false)
            this.smInfoRow('设备型号', 'TNT Desktop (x86_64)', false)
            this.smInfoRow('系统版本', this.sysVersionText(), false)
            this.smInfoRow('分辨率', `${Math.round(this.screenWidth)}×${Math.round(this.screenHeight)}`, false)
            this.smInfoRow('桌面版本', '3.0.11 (1000014)', true)
          }
          .width('100%')
          .backgroundColor(SM_CARD)
          .borderRadius(this.px(9))
          .clip(true)
          this.smNote('系统界面与图标素材取自 Smartisan R1 V6.0.4 固件；本机为 OpenHarmony 4.1 桌面。')
        } else {
          Column() {
            this.smInfoRow('当前状态', this.smPageTitle(), false)
            this.smInfoRow('接入情况', '尚未接入系统服务', true)
          }
          .width('100%')
          .backgroundColor(SM_CARD)
          .borderRadius(this.px(9))
          .clip(true)
          this.smNote('该设置项为锤子风格占位页，功能接入后此页会展示真实数据。')
        }
      }
      .width('100%')
      .padding({ left: this.px(14), right: this.px(14), top: this.px(10), bottom: this.px(24) })
    }
    .width('100%')
    .layoutWeight(1)
    .scrollBar(BarState.Off)
    .align(Alignment.Top)
  }

  @Builder
  private smDialKey(num: string, letters: string) {
    Column({ space: this.px(1) }) {
      Text(num)
        .fontSize(this.px(30))
        .fontWeight(FontWeight.Lighter)
        .fontColor('#333333')
        .fontFamily(TNT_FONT_FAMILY)
      Text(letters)
        .fontSize(this.px(9.5))
        .fontColor('#737373')
        .fontFamily(TNT_FONT_FAMILY)
        .height(this.px(12))
    }
    .layoutWeight(1)
    .height(this.px(64))
    .justifyContent(FlexAlign.Center)
    .borderRadius(this.px(32))
    .onClick(() => {
      if (this.smDialNum.length < 18) {
        this.smDialNum += num;
      }
    })
  }

  @Builder
  private smDialPad() {
    Column() {
      Row() {
        Blank()
        Text(this.smDialNum === '' ? '' : this.smDialNum)
          .fontSize(this.px(30))
          .fontWeight(FontWeight.Lighter)
          .fontColor('#57585B')
          .fontFamily(TNT_FONT_FAMILY)
          .maxLines(1)
          .textAlign(TextAlign.Center)
          .layoutWeight(1)
        Stack() {
          if (this.smDialNum !== '') {
            Image($rawfile('sm-dial-delete.png'))
              .width(this.px(26))
              .height(this.px(26))
              .objectFit(ImageFit.Contain)
          }
        }
        .width(this.px(56))
        .height(this.px(44))
        .onClick(() => {
          if (this.smDialNum.length > 0) {
            this.smDialNum = this.smDialNum.slice(0, this.smDialNum.length - 1);
          }
        })
      }
      .width('100%')
      .height(this.px(74))

      Column() {
        Row() {
          this.smDialKey('1', '')
          this.smDialKey('2', 'ABC')
          this.smDialKey('3', 'DEF')
        }
        .width('100%')
        Row() {
          this.smDialKey('4', 'GHI')
          this.smDialKey('5', 'JKL')
          this.smDialKey('6', 'MNO')
        }
        .width('100%')
        Row() {
          this.smDialKey('7', 'PQRS')
          this.smDialKey('8', 'TUV')
          this.smDialKey('9', 'WXYZ')
        }
        .width('100%')
        Row() {
          this.smDialKey('*', '')
          this.smDialKey('0', '+')
          this.smDialKey('#', '')
        }
        .width('100%')
      }
      .width('100%')
      .padding({ left: this.px(6), right: this.px(6) })

      Row() {
        Blank()
        Stack() {
          Image($rawfile('sm-call-fab.png'))
            .width(this.px(58))
            .height(this.px(58))
            .objectFit(ImageFit.Contain)
        }
        .width(this.px(58))
        .height(this.px(58))
        .onClick(() => {
          if (this.smDialNum === '') {
            this.notify('请输入号码');
          } else {
            this.notify('未安装电话模块，无法拨号');
          }
        })
        Blank()
      }
      .width('100%')
      .margin({ top: this.px(10) })

      Text('未安装 SIM 卡与电话模块，无法拨号')
        .fontSize(this.px(10))
        .fontColor(SM_SUB)
        .fontFamily(TNT_FONT_FAMILY)
        .width('100%')
        .textAlign(TextAlign.Center)
        .margin({ top: this.px(6) })
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  private smPhoneEmpty(kind: string) {
    Column({ space: this.px(12) }) {
      Image($rawfile(kind === 'recents' ? 'sm-empty-calllog.png' : 'sm-empty-contacts.png'))
        .width(this.px(96))
        .height(this.px(96))
        .objectFit(ImageFit.Contain)
        .opacity(0.85)
      Text(kind === 'recents' ? '暂无通话记录' : '暂无联系人')
        .fontSize(this.px(13))
        .fontColor(SM_SUB)
        .fontFamily(TNT_FONT_FAMILY)
      Text('未安装通讯录与通话记录数据服务')
        .fontSize(this.px(10))
        .fontColor('#4D000000')
        .fontFamily(TNT_FONT_FAMILY)
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  private smPhoneTabItem(tab: string, label: string) {
    Text(label)
      .fontSize(this.px(11))
      .fontColor(this.smPhoneTab === tab ? SM_ACCENT : '#80000000')
      .fontFamily(TNT_FONT_FAMILY)
      .layoutWeight(1)
      .height('100%')
      .textAlign(TextAlign.Center)
      .onClick(() => {
        this.smPhoneTab = tab;
      })
  }

  @Builder
  private smPhone() {
    Column() {
      if (this.smPhoneTab === 'dial') {
        this.smDialPad()
      } else {
        this.smPhoneEmpty(this.smPhoneTab)
      }

      Row() {
        this.smPhoneTabItem('dial', '拨号键盘')
        this.smPhoneTabItem('recents', '通话记录')
        this.smPhoneTabItem('contacts', '联系人')
      }
      .width('100%')
      .height(this.px(48))
      .backgroundColor(SM_CARD)
      .border({ width: { top: 1 }, color: SM_LINE })
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  private smStoreHeader() {
    Stack({ alignContent: Alignment.Center }) {
      Text('应用商店')
        .fontSize(this.px(17))
        .fontWeight(FontWeight.Medium)
        .fontColor('#FFFFFF')
        .fontFamily(TNT_FONT_FAMILY)

      Row() {
        Blank()
        Text('×')
          .fontSize(this.px(24))
          .fontColor('#FFFFFF')
          .fontFamily(TNT_FONT_FAMILY)
          .width(this.px(48))
          .height(this.px(56))
          .textAlign(TextAlign.Center)
          .onClick(() => this.closeSmartisan())
      }
      .width('100%')
      .height(this.px(56))
    }
    .width('100%')
    .height(this.px(56))
    .backgroundColor('#D03A34')
  }

  private storeAppList(): DesktopApp[] {
    return this.apps.filter((app: DesktopApp) => !this.isStoreApp(app));
  }

  @Builder
  private smStoreTabItem(tab: string, label: string) {
    Text(label)
      .fontSize(this.px(11.5))
      .fontColor(this.smStoreTab === tab ? '#DE393C' : '#A2A3A9')
      .fontFamily(TNT_FONT_FAMILY)
      .layoutWeight(1)
      .height('100%')
      .textAlign(TextAlign.Center)
      .onClick(() => {
        this.smStoreTab = tab;
      })
  }

  @Builder
  private smStoreRow(item: DesktopApp, last: boolean) {
    Column() {
      Row({ space: this.px(12) }) {
        this.appIcon(item, this.px(44))
        Column({ space: this.px(3) }) {
          Text(item.name)
            .fontSize(this.px(13.5))
            .fontWeight(FontWeight.Medium)
            .fontColor(SM_INK)
            .fontFamily(TNT_FONT_FAMILY)
            .maxLines(1)
          Text(item.system ? '系统应用 · 已安装' : '已安装')
            .fontSize(this.px(10))
            .fontColor('#4D515151')
            .fontFamily(TNT_FONT_FAMILY)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Row() {
          Text('打开')
            .fontSize(this.px(11))
            .fontColor('#DE393C')
            .fontFamily(TNT_FONT_FAMILY)
        }
        .height(this.px(26))
        .padding({ left: this.px(13), right: this.px(13) })
        .borderRadius(this.px(13))
        .border({ width: 1, color: '#DE393C' })
        .onClick(() => {
          this.closeSmartisan();
          void this.launch(item);
        })
      }
      .width('100%')
      .height(this.px(72))
      .padding({ left: this.px(14), right: this.px(14) })

      if (!last) {
        Column()
          .width('100%')
          .height(1)
          .backgroundColor(SM_LINE)
          .margin({ left: this.px(14) })
      }
    }
    .width('100%')
  }

  @Builder
  private smStore() {
    Column() {
      Scroll() {
        Column({ space: this.px(14) }) {
          Row({ space: this.px(7) }) {
            Image($rawfile('sm-gi-search.png'))
              .width(this.px(15))
              .height(this.px(15))
              .objectFit(ImageFit.Contain)
            Text('搜索应用')
              .fontSize(this.px(11.5))
              .fontColor('#99000000')
              .fontFamily(TNT_FONT_FAMILY)
          }
          .width('100%')
          .height(this.px(34))
          .padding({ left: this.px(14) })
          .borderRadius(this.px(17))
          .backgroundColor('#FFFFFF')
          .border({ width: 1, color: '#14000000' })
          .onClick(() => this.notify('商店搜索尚未接入'))

          Column({ space: this.px(5) }) {
            Row({ space: this.px(6) }) {
              Text('本机目录')
                .fontSize(this.px(10))
                .fontColor('#FFFFFF')
                .fontFamily(TNT_FONT_FAMILY)
                .padding({ left: this.px(7), right: this.px(7), top: this.px(2), bottom: this.px(2) })
                .borderRadius(this.px(4))
                .backgroundColor('#DE393C')
              Text('Smartisan 应用商店')
                .fontSize(this.px(13))
                .fontWeight(FontWeight.Medium)
                .fontColor(SM_INK)
                .fontFamily(TNT_FONT_FAMILY)
            }
            .width('100%')

            Text('商店网络服务尚未接入，当前展示本机已安装应用与系统组件。')
              .fontSize(this.px(10))
              .fontColor(SM_SUB)
              .fontFamily(TNT_FONT_FAMILY)
              .width('100%')
          }
          .width('100%')
          .padding(this.px(14))
          .borderRadius(this.px(10))
          .backgroundColor('#FFFFFF')

          if (this.smStoreTab === 'recommend') {
            Text('本机应用')
              .fontSize(this.px(11.5))
              .fontColor(SM_SUB)
              .fontFamily(TNT_FONT_FAMILY)
              .width('100%')
              .padding({ left: this.px(2) })

            Column() {
              ForEach(this.storeAppList(), (item: DesktopApp, index: number) => {
                this.smStoreRow(item, index === this.storeAppList().length - 1)
              }, (item: DesktopApp) => item.key)
            }
            .width('100%')
            .backgroundColor('#FFFFFF')
            .borderRadius(this.px(10))
            .clip(true)
          } else if (this.smStoreTab === 'rank') {
            Column({ space: this.px(8) }) {
              Text('排行榜')
                .fontSize(this.px(13))
                .fontColor(SM_INK)
                .fontFamily(TNT_FONT_FAMILY)
              Text('排行榜需要应用商店网络服务，当前设备未接入商店服务器。')
                .fontSize(this.px(10))
                .fontColor(SM_SUB)
                .fontFamily(TNT_FONT_FAMILY)
                .textAlign(TextAlign.Center)
            }
            .width('100%')
            .height(this.px(180))
            .justifyContent(FlexAlign.Center)
            .backgroundColor('#FFFFFF')
            .borderRadius(this.px(10))
          } else {
            Column() {
              Row() {
                Text('系统应用')
                  .fontSize(this.px(13))
                  .fontColor(SM_INK)
                  .fontFamily(TNT_FONT_FAMILY)
                  .layoutWeight(1)
                Text(`${this.storeAppList().filter((app: DesktopApp) => app.system).length} 个`)
                  .fontSize(this.px(11))
                  .fontColor(SM_SUB)
                  .fontFamily(TNT_FONT_FAMILY)
              }
              .width('100%')
              .height(this.px(60))
              .padding({ left: this.px(14), right: this.px(14) })
              .border({ width: { bottom: 1 }, color: SM_LINE })

              Row() {
                Text('用户应用')
                  .fontSize(this.px(13))
                  .fontColor(SM_INK)
                  .fontFamily(TNT_FONT_FAMILY)
                  .layoutWeight(1)
                Text(`${this.storeAppList().filter((app: DesktopApp) => !app.system).length} 个`)
                  .fontSize(this.px(11))
                  .fontColor(SM_SUB)
                  .fontFamily(TNT_FONT_FAMILY)
              }
              .width('100%')
              .height(this.px(60))
              .padding({ left: this.px(14), right: this.px(14) })
            }
            .width('100%')
            .backgroundColor('#FFFFFF')
            .borderRadius(this.px(10))
            .clip(true)
          }

          Text('商店界面配色取自 AppStoreSmartisan.apk：标题栏 #D03A34 · 选中页签 #DE393C')
            .fontSize(this.px(9.5))
            .fontColor('#4D000000')
            .fontFamily(TNT_FONT_FAMILY)
            .width('100%')
            .textAlign(TextAlign.Center)
        }
        .width('100%')
        .padding({ left: this.px(12), right: this.px(12), top: this.px(10), bottom: this.px(20) })
      }
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .align(Alignment.Top)

      Row() {
        this.smStoreTabItem('recommend', '推荐')
        this.smStoreTabItem('rank', '排行')
        this.smStoreTabItem('category', '分类')
      }
      .width('100%')
      .height(this.px(46))
      .backgroundColor('#FBFBFB')
      .border({ width: { top: 1 }, color: SM_LINE })
    }
    .width('100%')
    .layoutWeight(1)
    .backgroundColor('#FAFAFA')
  }

  @Builder
  private smWindow() {
    Column() {
      if (this.smApp === 'store') {
        this.smStoreHeader()
        this.smStore()
      } else if (this.smApp === 'files') {
        this.smFilesPage()
      } else if (this.smApp === 'camera') {
        this.smCameraPage()
      } else if (this.smApp === 'video') {
        this.smVideoPage()
      } else if (this.smApp === 'calculator') {
        this.smCalcPage()
      } else if (this.smApp === 'weather') {
        this.smWeatherPage()
      } else {
        this.smTopBar()

        if (this.smApp === 'settings') {
          if (this.smPage === 'root') {
            Column() {
              this.smSettingsRoot()
            }
            .width('100%')
            .layoutWeight(1)
            .transition(r3SlideX(16))
          } else {
            Column() {
              this.smSettingsPage()
            }
            .width('100%')
            .layoutWeight(1)
            .transition(r3SlideX(-16))
          }
        } else if (this.smApp === 'gallery') {
          this.smGalleryPage()
        } else if (this.smApp === 'handshaker') {
          this.smHandShakerPage()
        } else if (this.smApp === 'mms') {
          this.smMmsPage()
        } else if (this.smApp === 'contacts') {
          this.smContactsPage()
        } else if (this.smApp === 'notes') {
          this.smNotesPage()
        } else if (this.smApp === 'music') {
          this.smMusicPage()
        } else if (this.smApp === 'clock') {
          this.smClockPage()
        } else if (this.smApp === 'calendar') {
          this.smCalendarPage()
        } else if (this.smApp === 'recorder') {
          this.smRecorderPage()
        } else if (this.smApp === 'mail') {
          this.smMailPage()
        } else if (this.smApp === 'browser') {
          this.smBrowserPage()
        } else {
          this.smPhone()
        }
      }
    }
    .width(this.smWindowWidth())
    .height(this.smWindowHeight())
    .backgroundColor(this.smApp === 'store' ? '#FAFAFA'
      : ((this.smApp === 'camera' || this.smApp === 'video') ? '#0D0D0D'
        : (this.smApp === 'files' ? '#F4F4F4' : SM_BG)))
    .borderRadius(this.px(12))
    .border({ width: 1, color: '#33000000' })
    .shadow({
      radius: this.px(36 + this.winLift(this.smDragging, this.smHover)),
      color: this.smDragging ? '#8A000000' : '#70000000',
      offsetX: 0,
      offsetY: this.px(this.smDragging ? 28 : 20)
    })
    .scale({ x: this.smDragging ? 1.003 : 1, y: this.smDragging ? 1.003 : 1 })
    .animation({ duration: 160, curve: Curve.EaseOut })
    .onHover((isHover: boolean) => {
      this.smHover = isHover;
    })
    .gesture(PanGesture({ fingers: 1, direction: PanDirection.All, distance: 6 })
      .onActionStart((event: GestureEvent) => {
        const fingers = event.fingerList;
        const localY = fingers !== undefined && fingers.length > 0 ? fingers[0].localY : -1;
        if (localY >= 0 && localY <= this.px(52)) {
          this.smDragX0 = this.smWinX;
          this.smDragY0 = this.smWinY;
          this.smDragging = true;
        }
      })
      .onActionUpdate((event: GestureEvent) => {
        if (!this.smDragging) {
          return;
        }
        this.smWinX = this.winClampX(this.smDragX0 + event.offsetX);
        this.smWinY = this.winClampY(this.smDragY0 + event.offsetY);
      })
      .onActionEnd(() => {
        this.smDragging = false;
      })
      .onActionCancel(() => {
        this.smDragging = false;
      }))
    .clip(true)
  }

  @Builder
  private smFilesPage() {
    Column() {
      this.fmToolbar()
      Row() {
        this.fmSidebar()
        this.fmContent()
      }
      .width('100%')
      .layoutWeight(1)
      .alignItems(VerticalAlign.Top)
      this.fmStatusBar()
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#F4F4F4')
  }

  @Builder
  private fmToolbar() {
    Row({ space: this.px(10) }) {
      Row({ space: this.px(6) }) {
        Search({ value: this.fmQuery, placeholder: '搜索' })
          .layoutWeight(1)
          .height(this.px(30))
          .backgroundColor(Color.Transparent)
          .placeholderColor('#A3A3A3')
          .fontColor(SM_INK)
          .onChange((value: string) => {
            this.fmQuery = value;
          })
      }
      .width(this.px(this.compact() ? 200 : 248))
      .height(this.px(34))
      .padding({ left: this.px(12), right: this.px(6) })
      .borderRadius(this.px(17))
      .backgroundColor('#FFFFFF')
      .border({ width: 1, color: '#E4E4E4' })

      Text('‹')
        .fontSize(this.px(22))
        .fontColor(this.fmSelected === 'root' ? '#C9C9C9' : '#5C5C5C')
        .width(this.px(26))
        .height(this.px(30))
        .textAlign(TextAlign.Center)
        .onClick(() => {
          if (this.fmSelected !== 'root') {
            this.fmSelected = 'root';
          }
        })
      Text('›')
        .fontSize(this.px(22))
        .fontColor('#C9C9C9')
        .width(this.px(26))
        .height(this.px(30))
        .textAlign(TextAlign.Center)

      Blank()

      this.fmGridGlyph(true, true, 8, '#BFBFBF')
      Text('≡')
        .fontSize(this.px(17))
        .fontColor(this.fmView === 'list' ? '#3A3A3A' : '#BFBFBF')
        .width(this.px(30))
        .height(this.px(30))
        .textAlign(TextAlign.Center)
        .onClick(() => {
          this.fmView = 'list';
        })
      Text('×')
        .fontSize(this.px(22))
        .fontColor('#9B9B9B')
        .width(this.px(34))
        .height(this.px(30))
        .textAlign(TextAlign.Center)
        .onClick(() => this.closeSmartisan())
    }
    .width('100%')
    .height(this.px(56))
    .padding({ left: this.px(16), right: this.px(8) })
    .backgroundColor('#F4F4F4')
  }

  @Builder
  private fmGridGlyph(useState: boolean, toggle: boolean, size: number, idle: string) {
    Column({ space: this.px(3) }) {
      Row({ space: this.px(3) }) {
        Column()
          .width(this.px(size))
          .height(this.px(size))
          .borderRadius(this.px(1.5))
          .backgroundColor(useState && this.fmView === 'grid' ? '#3A3A3A' : idle)
        Column()
          .width(this.px(size))
          .height(this.px(size))
          .borderRadius(this.px(1.5))
          .backgroundColor(useState && this.fmView === 'grid' ? '#3A3A3A' : idle)
      }
      Row({ space: this.px(3) }) {
        Column()
          .width(this.px(size))
          .height(this.px(size))
          .borderRadius(this.px(1.5))
          .backgroundColor(useState && this.fmView === 'grid' ? '#3A3A3A' : idle)
        Column()
          .width(this.px(size))
          .height(this.px(size))
          .borderRadius(this.px(1.5))
          .backgroundColor(useState && this.fmView === 'grid' ? '#3A3A3A' : idle)
      }
    }
    .width(this.px(30))
    .height(this.px(30))
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .onClick(() => {
      if (toggle) {
        this.fmView = 'grid';
      }
    })
  }

  @Builder
  private fmSidebar() {
    Scroll() {
      Column({ space: this.px(2) }) {
        Text('常用')
          .fontSize(this.px(10.5))
          .fontColor('#A0A0A0')
          .fontFamily(TNT_FONT_FAMILY)
          .width('100%')
          .padding({ left: this.px(12), top: this.px(4), bottom: this.px(4) })

        this.fmSideRow('recent', '最近使用', -1, '')
        this.fmSideRow('desktop', '桌面', -1, '')
        this.fmSideRow('download', '下载', -1, '')
        this.fmSideRow('image', '图片', -1, '')
        this.fmSideRow('music', '音乐', -1, '')
        this.fmSideRow('video', '视频', -1, '')
        this.fmSideRow('document', '文档', -1, '')
        this.fmSideRow('unzip', '解压文件', -1, '')
        this.fmSideRow('install', '应用程序', -1, '')
        this.fmSideRow('compress', '压缩包', -1, '')
        this.fmSideRow('favorite', '收藏文件', -1, '')
        this.fmSideRow('trash', '回收站', -1, '')

        Text('存储')
          .fontSize(this.px(10.5))
          .fontColor('#A0A0A0')
          .fontFamily(TNT_FONT_FAMILY)
          .width('100%')
          .padding({ left: this.px(12), top: this.px(14), bottom: this.px(4) })

        this.fmSideRow('root', '全部文件', this.fmEntries.length, '#4A90D9')
        this.fmSideRow('s-image', '图片', this.fmKindCount('image'), '#F5A623')
        this.fmSideRow('s-video', '视频', this.fmKindCount('video'), '#E05B4A')
        this.fmSideRow('s-music', '音乐', this.fmKindCount('music'), '#C86DD7')
        this.fmSideRow('s-document', '文档', this.fmKindCount('document'), '#4A90D9')
      }
      .width('100%')
      .padding({ left: this.px(8), right: this.px(8), top: this.px(6), bottom: this.px(14) })
    }
    .width(this.px(this.compact() ? 168 : 198))
    .height('100%')
    .backgroundColor('#F4F4F4')
    .border({ width: { right: 1 }, color: '#E9E9E9' })
    .scrollBar(BarState.Off)
    .align(Alignment.TopStart)
  }

  @Builder
  private fmSideRow(kind: string, label: string, count: number, dot: string) {
    Row({ space: this.px(8) }) {
      if (dot !== '') {
        Column()
          .width(this.px(7))
          .height(this.px(7))
          .borderRadius(this.px(3.5))
          .backgroundColor(dot)
      }
      Text(label)
        .fontSize(this.px(12.5))
        .fontColor(this.fmSelected === kind ? '#1D1D1D' : '#555555')
        .fontFamily(TNT_FONT_FAMILY)
        .maxLines(1)
      Blank()
      if (count >= 0) {
        Text(`${count}`)
          .fontSize(this.px(10.5))
          .fontColor('#9C9C9C')
          .fontFamily(TNT_FONT_FAMILY)
      }
    }
    .width('100%')
    .height(this.px(33))
    .padding({ left: this.px(12), right: this.px(10) })
    .borderRadius(this.px(6))
    .backgroundColor(this.fmSelected === kind ? '#E9EDF1' : Color.Transparent)
    .onClick(() => {
      this.fmSelected = kind;
    })
  }

  @Builder
  private fmContent() {
    Column() {
      Text(`${this.fmSelected === 'root' ? '我的文件' : this.fmCategoryLabel(this.fmSelected)} (${this.fmFiltered().length})`)
        .fontSize(this.px(11.5))
        .fontColor('#8C8C8C')
        .fontFamily(TNT_FONT_FAMILY)
        .width('100%')
        .padding({ left: this.px(22), top: this.px(12), bottom: this.px(8) })

      if (!this.fmLoaded || this.fmFiltered().length === 0) {
        this.fmEmptyState()
      } else if (this.fmView === 'list') {
        this.fmListView()
      } else {
        Scroll() {
          Column({ space: this.px(12) }) {
            ForEach(this.rowIndexes(this.fmFiltered().length, this.compact() ? 4 : 6), (row: number) => {
              Row() {
                ForEach(this.fmRowSlice(this.fmFiltered(), row, this.compact() ? 4 : 6), (entry: DesktopFileEntry) => {
                  this.fmFileTile(entry)
                }, (entry: DesktopFileEntry) => `${entry.path}`)
              }
              .width('100%')
              .alignItems(VerticalAlign.Top)
            }, (row: number) => `${row}`)
          }
          .width('100%')
          .padding({ left: this.px(18), right: this.px(18), top: this.px(4), bottom: this.px(18) })
          .alignItems(HorizontalAlign.Start)
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .align(Alignment.TopStart)
      }
    }
    .layoutWeight(1)
    .height('100%')
    .backgroundColor('#FFFFFF')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private fmFileTile(entry: DesktopFileEntry) {
    Column() {
      Image($rawfile(this.fmEntryIconFile(entry)))
        .width(this.px(64))
        .height(this.px(64))
        .objectFit(ImageFit.Contain)
      Text(entry.name)
        .fontSize(this.px(12))
        .fontColor('#3C3C3C')
        .fontFamily(TNT_FONT_FAMILY)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
        .textAlign(TextAlign.Center)
        .margin({ top: this.px(6) })
      if (entry.kind !== 'folder') {
        Text(this.fmSize(entry.size))
          .fontSize(this.px(9.5))
          .fontColor('#ACACAC')
          .fontFamily(TNT_FONT_FAMILY)
          .maxLines(1)
          .width('100%')
          .textAlign(TextAlign.Center)
      }
    }
    .width(this.px(108))
    .height(this.px(108))
    .alignItems(HorizontalAlign.Center)
    .onClick(() => this.notify(`「${entry.name}」预览尚未接入`))
  }

  @Builder
  private fmListView() {
    Scroll() {
      Column() {
        ForEach(this.fmFiltered(), (entry: DesktopFileEntry, index: number) => {
          Column() {
            Row({ space: this.px(12) }) {
              Image($rawfile(this.fmEntryIconFile(entry)))
                .width(this.px(34))
                .height(this.px(34))
                .objectFit(ImageFit.Contain)
              Text(entry.name)
                .fontSize(this.px(12.5))
                .fontColor('#3C3C3C')
                .fontFamily(TNT_FONT_FAMILY)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
              Text(entry.kind === 'folder' ? '文件夹' : this.fmSize(entry.size))
                .fontSize(this.px(10.5))
                .fontColor('#A0A0A0')
                .fontFamily(TNT_FONT_FAMILY)
            }
            .width('100%')
            .height(this.px(50))
            .padding({ left: this.px(22), right: this.px(22) })

            if (index !== this.fmFiltered().length - 1) {
              Column()
                .width('100%')
                .height(1)
                .backgroundColor('#F0F0F0')
                .margin({ left: this.px(22) })
            }
          }
          .width('100%')
          .onClick(() => this.notify(`「${entry.name}」预览尚未接入`))
        }, (entry: DesktopFileEntry) => `${entry.path}`)
      }
      .width('100%')
    }
    .layoutWeight(1)
    .scrollBar(BarState.Off)
    .align(Alignment.TopStart)
  }

  @Builder
  private fmStatusBar() {
    Row({ space: this.px(10) }) {
      this.fmGridGlyph(false, false, 6, '#8A8A8A')
      Text(this.fmSelected === 'root' ? '全部文件' : this.fmCategoryLabel(this.fmSelected))
        .fontSize(this.px(11.5))
        .fontColor('#6B6B6B')
        .fontFamily(TNT_FONT_FAMILY)
      Blank()
      if (this.fmQuery !== '' || this.fmSelected !== 'root') {
        Text('清除筛选')
          .fontSize(this.px(11))
          .fontColor('#8A8A8A')
          .fontFamily(TNT_FONT_FAMILY)
          .onClick(() => {
            this.fmQuery = '';
            this.fmSelected = 'root';
          })
      }
      Text('返回')
        .fontSize(this.px(11))
        .fontColor('#D8563F')
        .fontFamily(TNT_FONT_FAMILY)
        .padding({ left: this.px(12), right: this.px(12), top: this.px(5), bottom: this.px(5) })
        .borderRadius(this.px(11))
        .backgroundColor('#FCEEEB')
        .onClick(() => this.closeSmartisan())
    }
    .width('100%')
    .height(this.px(42))
    .padding({ left: this.px(18), right: this.px(14) })
    .backgroundColor('#FAFAFA')
    .border({ width: { top: 1 }, color: '#ECECEC' })
  }

  @Builder
  private fmEmptyState() {
    Column({ space: this.px(10) }) {
      Image($rawfile('sm-fm-empty.png'))
        .width(this.px(150))
        .height(this.px(150))
        .objectFit(ImageFit.Contain)
      Text('暂无文件')
        .fontSize(this.px(14))
        .fontColor('#DBDBDB')
        .fontFamily(TNT_FONT_FAMILY)
      Text(this.fmNote !== '' ? this.fmNote : '当前镜像未授予公共存储读取权限，此处仅列出应用沙盒中的文件。')
        .fontSize(this.px(10.5))
        .fontColor(SM_SUB)
        .fontFamily(TNT_FONT_FAMILY)
        .textAlign(TextAlign.Center)
        .lineHeight(this.px(15))
        .padding({ left: this.px(28), right: this.px(28) })
    }
    .width('100%')
    .padding({ top: this.px(56) })
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  private smGalleryPage() {
    Column() {
      if (this.galTab === 'photos') {
        this.galPhotos()
      } else {
        this.galAlbums()
      }

      Row({ space: this.px(64) }) {
        this.galTabItem('photos', '照片')
        this.galTabItem('albums', '相册')
      }
      .width('100%')
      .height(this.px(46))
      .justifyContent(FlexAlign.Center)
      .backgroundColor('#F2F2F3')
      .border({ width: { top: 1 }, color: SM_LINE })
    }
    .width('100%')
    .layoutWeight(1)
    .transition(r3SlideX(-16))
  }

  @Builder
  private galTabItem(key: string, label: string) {
    Text(label)
      .fontSize(this.px(12))
      .fontWeight(this.galTab === key ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(this.galTab === key ? SM_ACCENT : SM_SUB)
      .fontFamily(TNT_FONT_FAMILY)
      .height(this.px(46))
      .onClick(() => {
        this.galTab = key;
      })
  }

  @Builder
  private galPhotos() {
    Column() {
      if (this.galImages().length === 0) {
        Column({ space: this.px(10) }) {
          Image($rawfile('sm-gal-empty.png'))
            .width(this.px(170))
            .height(this.px(170))
            .objectFit(ImageFit.Contain)
          Text('所有相册为空')
            .fontSize(this.px(14))
            .fontColor(SM_INK)
            .fontFamily(TNT_FONT_FAMILY)
          Text('手机中保存的图片和视频将会出现在这里')
            .fontSize(this.px(11))
            .fontColor(SM_SUB)
            .fontFamily(TNT_FONT_FAMILY)
          Text('当前镜像未授予公共媒体库读取权限，仅索引应用沙盒与截图目录。')
            .fontSize(this.px(10))
            .fontColor(SM_CHEV)
            .fontFamily(TNT_FONT_FAMILY)
            .textAlign(TextAlign.Center)
            .padding({ left: this.px(30), right: this.px(30), top: this.px(6) })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
      } else {
        Scroll() {
          Grid() {
            ForEach(this.galImages(), (entry: DesktopFileEntry) => {
              GridItem() {
                Image('file://' + (entry.path === undefined ? '' : entry.path))
                  .width('100%')
                  .aspectRatio(1)
                  .objectFit(ImageFit.Cover)
                  .onClick(() => this.notify('全屏查看尚未接入'))
              }
            }, (entry: DesktopFileEntry) => `${entry.path}`)
          }
          .columnsTemplate('1fr 1fr 1fr')
          .columnsGap(this.px(2))
          .rowsGap(this.px(2))
          .width('100%')
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
      }
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  private galAlbums() {
    Column() {
      Column({ space: this.px(8) }) {
        this.galAlbumRow('sm-gal-empty-cam.png', '相机相册', this.galImages().length, false)
        this.galAlbumRow('sm-gal-empty-cam.png', '屏幕截图', this.galImages().filter((e) => e.name.indexOf('screenshot') >= 0).length, false)
        this.galAlbumRow('sm-gal-empty-video.png', '视频', this.fmEntries.filter((e) => e.kind === 'video').length, true)
      }
      .width('100%')
      .backgroundColor(SM_CARD)
      .borderRadius(this.px(7))
      .margin({ top: this.px(14) })

      Text('版式、空态与文案取自 GallerySmartisan.apk（「所有相册为空」「手机中保存的图片和视频将会出现在这里」）')
        .fontSize(this.px(9.5))
        .fontColor(SM_CHEV)
        .fontFamily(TNT_FONT_FAMILY)
        .lineHeight(this.px(14))
        .width('100%')
        .padding({ left: this.px(12), right: this.px(12), top: this.px(14) })

      Blank()
    }
    .width('100%')
    .layoutWeight(1)
    .padding({ left: this.px(12), right: this.px(12) })
  }

  @Builder
  private galAlbumRow(icon: string, title: string, count: number, last: boolean) {
    Column() {
      Row({ space: this.px(12) }) {
        Image($rawfile(icon))
          .width(this.px(44))
          .height(this.px(44))
          .objectFit(ImageFit.Contain)
          .borderRadius(this.px(4))
        Column({ space: this.px(3) }) {
          Text(title)
            .fontSize(this.px(13))
            .fontColor(SM_INK)
            .fontFamily(TNT_FONT_FAMILY)
          Text(`${count} 张`)
            .fontSize(this.px(10.5))
            .fontColor(SM_SUB)
            .fontFamily(TNT_FONT_FAMILY)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        Image($rawfile('sm-gi-arrow.png'))
          .width(this.px(10))
          .height(this.px(13))
          .objectFit(ImageFit.Contain)
      }
      .width('100%')
      .height(this.px(66))
      .padding({ left: this.px(14), right: this.px(14) })

      if (!last) {
        Column()
          .width('100%')
          .height(1)
          .backgroundColor(SM_LINE)
          .margin({ left: this.px(14) })
      }
    }
    .width('100%')
    .onClick(() => this.notify(count === 0 ? '该相册暂无内容' : '相册查看尚未接入'))
  }

  @Builder
  private smHandShakerPage() {
    Column() {
      Column({ space: this.px(10) }) {
        Image($rawfile(this.hsPairedName !== '' ? 'sm-hs-phone.png' : 'sm-hs-phone-off.png'))
          .width(this.px(120))
          .height(this.px(120))
          .objectFit(ImageFit.Contain)
          .margin({ top: this.px(28) })

        Text(this.hsPairedName !== '' ? this.hsPairedName : '未连接设备')
          .fontSize(this.px(16))
          .fontWeight(FontWeight.Medium)
          .fontColor(SM_INK)
          .fontFamily(TNT_FONT_FAMILY)

        Text(this.hsPairedName !== ''
          ? '已通过无线 TNT 通道连接，可发送文件或打开无线 TNT 面板。'
          : '在手机上打开 HandShaker，或在本机开启无线发现后按配对码连接。')
          .fontSize(this.px(11))
          .fontColor(SM_SUB)
          .fontFamily(TNT_FONT_FAMILY)
          .textAlign(TextAlign.Center)
          .lineHeight(this.px(16))
          .padding({ left: this.px(34), right: this.px(34) })

        if (this.hsCode !== '' && this.hsPairedName === '') {
          Column({ space: this.px(6) }) {
            Text(this.hsCode)
              .fontSize(this.px(28))
              .fontWeight(FontWeight.Bold)
              .fontColor(SM_INK)
              .fontFamily(TNT_FONT_FAMILY)
              .letterSpacing(this.px(4))
            Text('在手机端输入配对码')
              .fontSize(this.px(10))
              .fontColor(SM_SUB)
              .fontFamily(TNT_FONT_FAMILY)
          }
          .width(this.px(240))
          .padding({ top: this.px(14), bottom: this.px(14) })
          .backgroundColor(SM_CARD)
          .borderRadius(this.px(7))
        }

        Row({ space: this.px(10) }) {
          Button(this.hsDiscoveryOn ? '关闭无线发现' : '开启无线发现')
            .fontSize(this.px(11.5))
            .fontColor(SM_INK)
            .backgroundColor('#EFEFF0')
            .height(this.px(34))
            .borderRadius(this.px(17))
            .onClick(() => {
              void CrossDeviceService.setDiscoveryEnabled(!this.hsDiscoveryOn).catch((error: Error) => {
                this.notify(`无线发现切换失败：${error.message}`);
              });
            })
          Button('打开无线 TNT')
            .fontSize(this.px(11.5))
            .fontColor('#FFFFFF')
            .backgroundColor(SM_ACCENT)
            .height(this.px(34))
            .borderRadius(this.px(17))
            .onClick(() => {
              this.closeSmartisan();
              this.openCrossDevice();
            })
        }
        .margin({ top: this.px(6) })

        if (this.hsStatus !== '') {
          Text(this.hsStatus)
            .fontSize(this.px(10))
            .fontColor(SM_CHEV)
            .fontFamily(TNT_FONT_FAMILY)
            .maxLines(2)
            .padding({ left: this.px(24), right: this.px(24) })
        }
      }
      .width('100%')
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Center)

      Text('图形取自 HandShaker.apk（phone_connected / phone_disconnected）；连接与配对状态来自本机 CrossDeviceService，未连接真实外部设备时仅展示本机发现状态。')
        .fontSize(this.px(9.5))
        .fontColor(SM_CHEV)
        .fontFamily(TNT_FONT_FAMILY)
        .lineHeight(this.px(14))
        .width('100%')
        .padding({ left: this.px(16), right: this.px(16), bottom: this.px(16) })
    }
    .width('100%')
    .layoutWeight(1)
    .transition(r3SlideX(-16))
  }

  @Builder
  private smAvatar(name: string, tint: string, size: number) {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width(this.px(size))
        .height(this.px(size))
        .borderRadius(this.px(size / 2))
        .backgroundColor(tint)
      Text(this.wordFirst(name))
        .fontSize(this.px(size * 0.42))
        .fontColor('#FFFFFF')
        .fontFamily(TNT_FONT_FAMILY)
    }
    .width(this.px(size))
    .height(this.px(size))
  }

  @Builder
  private smSearchBar(placeholder: string, value: string, onChange: (value: string) => void) {
    Row({ space: this.px(8) }) {
      Image($rawfile('sm-gi-search.png'))
        .width(this.px(15))
        .height(this.px(15))
        .objectFit(ImageFit.Contain)
      TextInput({ placeholder, text: value })
        .fontSize(this.px(12))
        .fontColor(SM_INK)
        .placeholderColor(SM_CHEV)
        .placeholderFont({ size: this.px(12) })
        .fontFamily(TNT_FONT_FAMILY)
        .backgroundColor(Color.Transparent)
        .height(this.px(34))
        .layoutWeight(1)
        .onChange(onChange)
    }
    .width('100%')
    .height(this.px(34))
    .padding({ left: this.px(10), right: this.px(10) })
    .backgroundColor(SM_CARD)
    .borderRadius(this.px(8))
    .margin({ top: this.px(10), bottom: this.px(8) })
  }

  @Builder
  private smMmsPage() {
    Column() {
      if (this.mmsThread < 0) {
        this.smMmsList()
      } else {
        this.smMmsThreadView()
      }
    }
    .width('100%')
    .layoutWeight(1)
    .transition(r3SlideX(-16))
  }

  @Builder
  private smMmsList() {
    Column() {
      Column() {
        this.smSearchBar('搜索短信', this.mmsQuery, (value: string) => { this.mmsQuery = value; })
      }
      .width('100%')
      .padding({ left: this.px(12), right: this.px(12) })

      if (this.mmsVisible().length === 0) {
        Column({ space: this.px(8) }) {
          Text('没有短信')
            .fontSize(this.px(14))
            .fontColor(SM_INK)
            .fontFamily(TNT_FONT_FAMILY)
          Text('试试其他关键字，或新建一条会话。')
            .fontSize(this.px(11))
            .fontColor(SM_SUB)
            .fontFamily(TNT_FONT_FAMILY)
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        Scroll() {
          Column() {
            ForEach(this.mmsVisible(), (thread: SmMmsThread) => {
              this.smMmsRow(thread)
            }, (thread: SmMmsThread) => `${thread.id}`)
          }
          .width('100%')
          .backgroundColor(SM_CARD)
          .borderRadius(this.px(7))
          .margin({ left: this.px(12), right: this.px(12), top: this.px(4), bottom: this.px(14) })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .align(Alignment.Top)
      }

      Text('会话为界面示例；本镜像未授予短信数据读取权限，真实短信记录不会显示。版式取自 MmsSmartisan.apk（会话日期 #567ACE、摘要 #999999、草稿 #D44D44）。')
        .fontSize(this.px(9.5))
        .fontColor(SM_CHEV)
        .fontFamily(TNT_FONT_FAMILY)
        .lineHeight(this.px(14))
        .width('100%')
        .padding({ left: this.px(16), right: this.px(16), bottom: this.px(12) })
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  private smMmsRow(thread: SmMmsThread) {
    Column() {
      Row({ space: this.px(12) }) {
        this.smAvatar(thread.name, thread.tint, 42)
        Column({ space: this.px(3) }) {
          Text(thread.name)
            .fontSize(this.px(13.5))
            .fontColor('#CC000000')
            .fontFamily(TNT_FONT_FAMILY)
            .maxLines(1)
          Text(thread.snippet)
            .fontSize(this.px(11))
            .fontColor(MMS_SUB)
            .fontFamily(TNT_FONT_FAMILY)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Column({ space: this.px(5) }) {
          Text(thread.time)
            .fontSize(this.px(10))
            .fontColor(thread.unread > 0 ? MMS_BLUE : '#B3B3B3')
            .fontFamily(TNT_FONT_FAMILY)
          if (thread.unread > 0) {
            Stack({ alignContent: Alignment.Center }) {
              Column()
                .width(this.px(16))
                .height(this.px(16))
                .borderRadius(this.px(8))
                .backgroundColor(MMS_DRAFT)
              Text(`${thread.unread}`)
                .fontSize(this.px(9))
                .fontColor('#FFFFFF')
                .fontFamily(TNT_FONT_FAMILY)
            }
          }
        }
        .height(this.px(42))
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.End)
      }
      .width('100%')
      .height(this.px(68))
      .padding({ left: this.px(14), right: this.px(14) })
      .onClick(() => {
        this.mmsThread = this.mmsThreads.indexOf(thread);
        this.mmsDraft = '';
      })
    }
    .width('100%')
  }

  @Builder
  private smMmsThreadView() {
    Column() {
      Scroll() {
        Column({ space: this.px(10) }) {
          ForEach(this.mmsThreads[this.mmsThread].msgs, (msg: SmMmsMessage) => {
            this.smMmsBubble(msg, this.mmsThreads[this.mmsThread].tint)
          }, (msg: SmMmsMessage, index: number) => `${index}-${msg.time}`)
        }
        .width('100%')
        .padding({ left: this.px(12), right: this.px(12), top: this.px(14), bottom: this.px(14) })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .align(Alignment.Top)

      Row({ space: this.px(8) }) {
        TextInput({ placeholder: '短信', text: this.mmsDraft })
          .fontSize(this.px(12.5))
          .fontColor(SM_INK)
          .placeholderColor(SM_CHEV)
          .placeholderFont({ size: this.px(12.5) })
          .fontFamily(TNT_FONT_FAMILY)
          .backgroundColor(Color.Transparent)
          .height(this.px(38))
          .layoutWeight(1)
          .onChange((value: string) => { this.mmsDraft = value; })
          .onSubmit(() => this.sendMms())
        Stack({ alignContent: Alignment.Center }) {
          Column()
            .width(this.px(32))
            .height(this.px(32))
            .borderRadius(this.px(16))
            .backgroundColor(this.mmsDraft.trim() === '' ? '#E5E5E6' : SM_ACCENT)
          Text('↑')
            .fontSize(this.px(17))
            .fontColor('#FFFFFF')
            .fontFamily(TNT_FONT_FAMILY)
        }
        .width(this.px(38))
        .height(this.px(38))
        .onClick(() => this.sendMms())
      }
      .width('100%')
      .height(this.px(50))
      .padding({ left: this.px(12), right: this.px(10) })
      .backgroundColor(SM_CARD)
      .border({ width: { top: 1 }, color: SM_LINE })
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  private smMmsBubble(msg: SmMmsMessage, tint: string) {
    Row() {
      if (!msg.out) {
        this.smAvatar(this.mmsThreads[this.mmsThread].name, tint, 30)
        Column({ space: this.px(4) }) {
          Text(msg.text)
            .fontSize(this.px(12.5))
            .fontColor('#E6000000')
            .fontFamily(TNT_FONT_FAMILY)
            .lineHeight(this.px(18))
          Text(msg.time)
            .fontSize(this.px(9))
            .fontColor('#B3B3B3')
            .fontFamily(TNT_FONT_FAMILY)
        }
        .constraintSize({ maxWidth: '72%' })
        .padding({ left: this.px(11), right: this.px(11), top: this.px(8), bottom: this.px(7) })
        .backgroundColor('#FFFFFF')
        .borderRadius(this.px(12))
        .border({ width: 1, color: '#1A000000' })
        .alignItems(HorizontalAlign.Start)
        .margin({ left: this.px(8) })
        Blank()
      } else {
        Blank()
        Column({ space: this.px(4) }) {
          Text(msg.text)
            .fontSize(this.px(12.5))
            .fontColor('#FFFFFF')
            .fontFamily(TNT_FONT_FAMILY)
            .lineHeight(this.px(18))
          Text(msg.time)
            .fontSize(this.px(9))
            .fontColor('#B3FFFFFF')
            .fontFamily(TNT_FONT_FAMILY)
        }
        .constraintSize({ maxWidth: '72%' })
        .padding({ left: this.px(11), right: this.px(11), top: this.px(8), bottom: this.px(7) })
        .backgroundColor(SM_ACCENT)
        .borderRadius(this.px(12))
        .alignItems(HorizontalAlign.Start)
      }
    }
    .width('100%')
  }

  @Builder
  private smContactsPage() {
    Column() {
      if (this.ctSel === '') {
        this.smContactsList()
      } else {
        this.smContactDetail()
      }
    }
    .width('100%')
    .layoutWeight(1)
    .transition(r3SlideX(-16))
  }

  @Builder
  private smContactsList() {
    Column() {
      Column() {
        this.smSearchBar('搜索联系人', this.ctQuery, (value: string) => { this.ctQuery = value; })
      }
      .width('100%')
      .padding({ left: this.px(12), right: this.px(12) })

      Scroll() {
        Column() {
          ForEach(this.contactSections(), (section: string) => {
            Text(section)
              .fontSize(this.px(11))
              .fontColor('#888888')
              .fontFamily(TNT_FONT_FAMILY)
              .width('100%')
              .padding({ left: this.px(16), top: this.px(10), bottom: this.px(4) })

            Column() {
              ForEach(this.smContacts().filter((contact: SmContact) => contact.section === section), (contact: SmContact, index: number) => {
                this.smContactRow(contact, index === this.smContacts().filter((item: SmContact) => item.section === section).length - 1)
              }, (contact: SmContact) => contact.name)
            }
            .width('100%')
            .backgroundColor(SM_CARD)
            .borderRadius(this.px(7))
            .margin({ left: this.px(12), right: this.px(12) })
          }, (section: string) => section)

          Text('联系人为界面示例；本镜像未授权读取通讯录数据库。头像沿用锤子通讯录的字母色块。')
            .fontSize(this.px(9.5))
            .fontColor(SM_CHEV)
            .fontFamily(TNT_FONT_FAMILY)
            .lineHeight(this.px(14))
            .width('100%')
            .padding({ left: this.px(16), right: this.px(16), top: this.px(14), bottom: this.px(16) })
        }
        .width('100%')
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .align(Alignment.Top)
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  private smContactRow(contact: SmContact, last: boolean) {
    Column() {
      Row({ space: this.px(12) }) {
        this.smAvatar(contact.name, contact.tint, 36)
        Column({ space: this.px(2) }) {
          Text(contact.name)
            .fontSize(this.px(13.5))
            .fontColor('#333333')
            .fontFamily(TNT_FONT_FAMILY)
          Text(contact.phone)
            .fontSize(this.px(10.5))
            .fontColor('#888888')
            .fontFamily(TNT_FONT_FAMILY)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        Image($rawfile('sm-gi-arrow.png'))
          .width(this.px(10))
          .height(this.px(13))
          .objectFit(ImageFit.Contain)
      }
      .width('100%')
      .height(this.px(56))
      .padding({ left: this.px(14), right: this.px(14) })
      .onClick(() => { this.ctSel = contact.name; })

      if (!last) {
        Column()
          .width('100%')
          .height(1)
          .backgroundColor(SM_LINE)
          .margin({ left: this.px(62) })
      }
    }
    .width('100%')
  }

  @Builder
  private smContactDetail() {
    Column() {
      Column({ space: this.px(10) }) {
        this.smAvatar(this.ctSel, '#7BA7D9', 76)
        Text(this.ctSel)
          .fontSize(this.px(19))
          .fontColor('#333333')
          .fontFamily(TNT_FONT_FAMILY)
        Text(this.ctSel === '' ? '' : this.contactByName(this.ctSel)?.phone ?? '')
          .fontSize(this.px(11.5))
          .fontColor('#888888')
          .fontFamily(TNT_FONT_FAMILY)

        Row({ space: this.px(10) }) {
          Button('发信息')
            .fontSize(this.px(12))
            .fontColor('#FFFFFF')
            .backgroundColor(SM_ACCENT)
            .height(this.px(34))
            .borderRadius(this.px(17))
            .onClick(() => {
              this.openSmartisanExtra('mms');
            })
          Button('拨号')
            .fontSize(this.px(12))
            .fontColor('#333333')
            .backgroundColor('#EFEFF0')
            .height(this.px(34))
            .borderRadius(this.px(17))
            .onClick(() => {
              this.openSmartisanPhone();
            })
        }
        .margin({ top: this.px(6) })
      }
      .width('100%')
      .padding({ top: this.px(26), bottom: this.px(20) })
      .alignItems(HorizontalAlign.Center)

      Column() {
        this.smInfoRow('手机', this.contactByName(this.ctSel)?.phone ?? '', false)
        this.smInfoRow('邮箱', this.contactByName(this.ctSel)?.mail ?? '', false)
        this.smInfoRow('备注', '示例联系人', true)
      }
      .width('100%')
      .backgroundColor(SM_CARD)
      .borderRadius(this.px(7))
      .margin({ left: this.px(12), right: this.px(12) })

      Text('版式取自 ContactsSmartisan.apk：字母分组、圆角联系人卡片、白底列表。')
        .fontSize(this.px(9.5))
        .fontColor(SM_CHEV)
        .fontFamily(TNT_FONT_FAMILY)
        .width('100%')
        .padding({ left: this.px(16), right: this.px(16), top: this.px(14) })

      Blank()
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  private smNotesPage() {
    Stack() {
      Image($rawfile('note_background.png'))
        .width('100%')
        .height('100%')
        .objectFit(ImageFit.Fill)

      if (this.ntSel < 0) {
        this.smNotesList()
      } else {
        this.smNoteEditor()
      }
    }
    .width('100%')
    .layoutWeight(1)
    .transition(r3SlideX(-16))
  }

  @Builder
  private smNotesList() {
    Column() {
      if (this.smNotes2.length === 0) {
        Column({ space: this.px(10) }) {
          Image($rawfile('note_empty.png'))
            .width(this.px(150))
            .height(this.px(150))
            .objectFit(ImageFit.Contain)
          Text('没有任何便签')
            .fontSize(this.px(14))
            .fontColor('#D0B693')
            .fontFamily(TNT_FONT_FAMILY)
          Text('点击右上角按钮新建便签')
            .fontSize(this.px(11))
            .fontColor('#D0B693')
            .fontFamily(TNT_FONT_FAMILY)
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        Scroll() {
          Column() {
            ForEach(this.smNotes2, (note: SmNote, index: number) => {
              this.smNoteRow(note, index, index === this.smNotes2.length - 1)
            }, (note: SmNote) => `${note.id}`)
          }
          .width('100%')
          .padding({ left: this.px(18), right: this.px(18), top: this.px(6) })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .align(Alignment.Top)
      }

      Text('纸张纹理与墨色取自 NotesSmartisan.apk（note_background.png、#6E482F、#B9A691）。长按拖动排序尚未接入。')
        .fontSize(this.px(9))
        .fontColor('#C9AE8C')
        .fontFamily(TNT_FONT_FAMILY)
        .lineHeight(this.px(13))
        .width('100%')
        .padding({ left: this.px(18), right: this.px(18), bottom: this.px(10) })
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  private smNoteRow(note: SmNote, index: number, last: boolean) {
    Column() {
      Column({ space: this.px(5) }) {
        Text(note.time)
          .fontSize(this.px(10))
          .fontColor(NOTE_TIME)
          .fontFamily(TNT_FONT_FAMILY)
        Text(note.title)
          .fontSize(this.px(14))
          .fontColor(NOTE_INK)
          .fontFamily(TNT_FONT_FAMILY)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding({ top: this.px(12), bottom: this.px(12) })

      if (!last) {
        Column()
          .width('100%')
          .height(1)
          .backgroundColor(NOTE_LINE)
      }
    }
    .width('100%')
    .onClick(() => this.openNote(index))
  }

  @Builder
  private smNoteEditor() {
    Column() {
      Row() {
        Text(this.smNotes2[this.ntSel].time)
          .fontSize(this.px(10))
          .fontColor(NOTE_TIME)
          .fontFamily(TNT_FONT_FAMILY)
        Blank()
        Text(this.smNotes2[this.ntSel].fav ? '已收藏' : '')
          .fontSize(this.px(10))
          .fontColor(NOTE_TIME)
          .fontFamily(TNT_FONT_FAMILY)
      }
      .width('100%')
      .padding({ left: this.px(20), right: this.px(20), top: this.px(10) })

      TextArea({ text: this.ntDraft, placeholder: '写点什么…' })
        .fontSize(this.px(14))
        .fontColor(NOTE_INK)
        .placeholderColor('#C9AE8C')
        .fontFamily(TNT_FONT_FAMILY)
        .backgroundColor(Color.Transparent)
        .width('100%')
        .layoutWeight(1)
        .padding({ left: this.px(20), right: this.px(20), top: this.px(6), bottom: this.px(16) })
        .onChange((value: string) => { this.ntDraft = value; })
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  private smCalcPage() {
    Column() {
      Row() {
        Text('')
          .layoutWeight(1)
        Text('×')
          .fontSize(this.px(22))
          .fontColor('#666666')
          .fontFamily(TNT_FONT_FAMILY)
          .width(this.px(40))
          .height(this.px(40))
          .textAlign(TextAlign.Center)
          .onClick(() => this.closeSmartisan())
      }
      .width('100%')
      .height(this.px(40))

      Column() {
        Text(this.calcSmall)
          .fontSize(this.px(14))
          .fontColor('#8A8A88')
          .fontFamily(TNT_FONT_FAMILY)
          .width('100%')
          .textAlign(TextAlign.End)
          .maxLines(1)
        Text(this.calcDisplay)
          .fontSize(this.px(this.calcDisplay.length > 10 ? 26 : (this.calcDisplay.length > 7 ? 34 : 44)))
          .fontWeight(FontWeight.Lighter)
          .fontColor('#333331')
          .fontFamily(TNT_FONT_FAMILY)
          .width('100%')
          .textAlign(TextAlign.End)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')
      .height(this.px(150))
      .justifyContent(FlexAlign.End)
      .padding({ right: this.px(18), bottom: this.px(10) })

      Row({ space: this.px(4) }) {
        this.smCalcKey('MC', 'black', 0.5)
        this.smCalcKey('M+', 'black', 0.5)
        this.smCalcKey('M−', 'black', 0.5)
        this.smCalcKey('MR', 'black', 0.5)
      }
      .width('100%')
      .height(this.px(30))
      .padding({ left: this.px(8), right: this.px(8) })

      Row({ space: this.px(4) }) {
        this.smCalcKey('⌫', 'grey', 1)
        this.smCalcKey('±', 'grey', 1)
        this.smCalcKey('÷', 'grey', 1)
        this.smCalcKey('×', 'grey', 1)
      }
      .width('100%')
      .layoutWeight(1)
      .padding({ left: this.px(8), right: this.px(8), top: this.px(4) })

      Row({ space: this.px(4) }) {
        this.smCalcKey('7', 'white', 1)
        this.smCalcKey('8', 'white', 1)
        this.smCalcKey('9', 'white', 1)
        this.smCalcKey('−', 'grey', 1)
      }
      .width('100%')
      .layoutWeight(1)
      .padding({ left: this.px(8), right: this.px(8), top: this.px(4) })

      Row({ space: this.px(4) }) {
        this.smCalcKey('4', 'white', 1)
        this.smCalcKey('5', 'white', 1)
        this.smCalcKey('6', 'white', 1)
        this.smCalcKey('+', 'grey', 1)
      }
      .width('100%')
      .layoutWeight(1)
      .padding({ left: this.px(8), right: this.px(8), top: this.px(4) })

      Row({ space: this.px(4) }) {
        Column({ space: this.px(4) }) {
          Row({ space: this.px(4) }) {
            this.smCalcKey('1', 'white', 1)
            this.smCalcKey('2', 'white', 1)
            this.smCalcKey('3', 'white', 1)
          }
          .width('100%')
          .layoutWeight(1)
          Row({ space: this.px(4) }) {
            Column() {
              this.smCalcKey('0', 'white', 2)
            }
            .layoutWeight(2)
            this.smCalcKey('.', 'white', 1)
          }
          .width('100%')
          .layoutWeight(1)
        }
        .layoutWeight(3)

        Column() {
          this.smCalcKey('=', 'orange', 1)
        }
        .layoutWeight(1)
      }
      .width('100%')
      .layoutWeight(2)
      .padding({ left: this.px(8), right: this.px(8), top: this.px(4), bottom: this.px(8) })

      Text('配色与键位取自 CalculatorSmartisan.apk：#E5E4E3 背景、#F3F2EF 数字键、#707070 运算键、#434341 记忆键、#F77E4D 等号。')
        .fontSize(this.px(8.5))
        .fontColor('#8C8C8A')
        .fontFamily(TNT_FONT_FAMILY)
        .lineHeight(this.px(12))
        .width('100%')
        .padding({ left: this.px(12), right: this.px(12), bottom: this.px(8) })
    }
    .width('100%')
    .layoutWeight(1)
    .backgroundColor(CALC_BG)
  }

  @Builder
  private smCalcKey(label: string, kind: string, weight: number) {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .borderRadius(this.px(9))
        .backgroundColor(kind === 'white' ? CALC_WHITE
          : (kind === 'grey' ? CALC_GREY : (kind === 'orange' ? CALC_ORANGE : CALC_BLACK)))
      Text(label)
        .fontSize(this.px(kind === 'black' ? 11 : (label === '⌫' ? 19 : 24)))
        .fontWeight(FontWeight.Lighter)
        .fontColor(kind === 'white' ? '#4A4A48' : (kind === 'black' ? '#BBBBBB' : '#FFFFFF'))
        .fontFamily(TNT_FONT_FAMILY)
    }
    .layoutWeight(weight)
    .height('100%')
    .onClick(() => this.calcTap(label))
  }

  private smSongs(): SmSong[] {
    return [
      { title: '晴天', artist: '周杰伦', album: '叶惠美', duration: '04:29' },
      { title: '平凡之路', artist: '朴树', album: '猎户星座', duration: '05:02' },
      { title: '夜空中最亮的星', artist: '逃跑计划', album: '世界', duration: '04:12' },
      { title: '董小姐', artist: '宋冬野', album: '安和桥北', duration: '04:42' },
      { title: '南山南', artist: '马頔', album: '孤岛', duration: '04:55' },
      { title: '春风十里', artist: '鹿先森乐队', album: '春风十里', duration: '04:26' }
    ];
  }

  private muTint(index: number): string {
    const tints = ['#DDB98A', '#A9C0DA', '#D3AEAE', '#AFC9A8', '#DEC9A5', '#C2AED6'];
    return tints[index % tints.length];
  }

  private muArtists(): string[] {
    const names: string[] = [];
    for (const song of this.smSongs()) {
      if (!names.includes(song.artist)) {
        names.push(song.artist);
      }
    }
    return names;
  }

  private muElapsed(song: SmSong, progress: number): string {
    const parts = song.duration.split(':');
    const total = Number(parts[0]) * 60 + Number(parts[1]);
    const seconds = Math.round(total * progress / 100);
    return `${this.pad(Math.floor(seconds / 60))}:${this.pad(seconds % 60)}`;
  }

  @Builder
  private smMusicPage() {
    Column() {
      if (this.muScreen) {
        this.smMusicNowPlaying()
      } else {
        this.smMusicLibrary()
      }
    }
    .width('100%')
    .layoutWeight(1)
    .transition(r3SlideX(-16))
  }

  @Builder
  private smMusicLibrary() {
    Column() {
      Row() {
        this.smMusicTab('songs', '歌曲')
        this.smMusicTab('artists', '艺术家')
        this.smMusicTab('albums', '专辑')
      }
      .width('100%')
      .height(this.px(38))
      .padding({ left: this.px(8), right: this.px(8) })
      .backgroundColor('#FAFAFA')
      .border({ width: { bottom: 1 }, color: SM_LINE })

      if (this.muTab === 'songs') {
        this.smMusicSongList()
      } else if (this.muTab === 'artists') {
        this.smMusicArtists()
      } else {
        this.smMusicAlbums()
      }

      this.smMusicBar()
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  private smMusicTab(key: string, label: string) {
    Column() {
      Text(label)
        .fontSize(this.px(12.5))
        .fontWeight(this.muTab === key ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.muTab === key ? MU_ACCENT : '#7F8286')
        .fontFamily(TNT_FONT_FAMILY)
      Column()
        .width(this.px(22))
        .height(this.px(2))
        .borderRadius(1)
        .backgroundColor(this.muTab === key ? MU_ACCENT : Color.Transparent)
    }
    .layoutWeight(1)
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .onClick(() => {
      this.muTab = key;
      this.muScreen = false;
    })
  }

  @Builder
  private smMusicSongList() {
    Scroll() {
      Column() {
        ForEach(this.smSongs(), (song: SmSong, index: number) => {
          this.smMusicSongRow(song, index, index === this.smSongs().length - 1)
        }, (song: SmSong) => `${song.title}`)
      }
      .width('100%')
      .backgroundColor(SM_CARD)
      .margin({ top: this.px(10), left: this.px(12), right: this.px(12) })
      .borderRadius(this.px(7))
    }
    .layoutWeight(1)
    .scrollBar(BarState.Off)
    .align(Alignment.Top)
  }

  @Builder
  private smMusicSongRow(song: SmSong, index: number, last: boolean) {
    Column() {
      Row({ space: this.px(10) }) {
        Text(`${index + 1}`)
          .fontSize(this.px(11))
          .fontColor('#C4C4C4')
          .fontFamily(TNT_FONT_FAMILY)
          .width(this.px(18))
          .textAlign(TextAlign.Center)
        Column({ space: this.px(2) }) {
          Text(song.title)
            .fontSize(this.px(13.5))
            .fontColor(this.muSong === index ? MU_ACCENT : MU_INK)
            .fontFamily(TNT_FONT_FAMILY)
            .maxLines(1)
          Text(`${song.artist} · ${song.album}`)
            .fontSize(this.px(10))
            .fontColor(MU_SUB)
            .fontFamily(TNT_FONT_FAMILY)
            .maxLines(1)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        Text(song.duration)
          .fontSize(this.px(10.5))
          .fontColor(MU_SUB)
          .fontFamily(TNT_FONT_FAMILY)
      }
      .width('100%')
      .height(this.px(54))
      .padding({ left: this.px(12), right: this.px(14) })
      .onClick(() => {
        this.muSong = index;
        this.muPlaying = true;
        this.muProgress = 0;
        this.muScreen = true;
      })

      if (!last) {
        Column()
          .width('100%')
          .height(1)
          .backgroundColor('#EBEBEB')
          .margin({ left: this.px(40) })
      }
    }
    .width('100%')
  }

  @Builder
  private smMusicArtists() {
    Scroll() {
      Grid() {
        ForEach(this.muArtists(), (artist: string, index: number) => {
          GridItem() {
            Column({ space: this.px(8) }) {
              Stack({ alignContent: Alignment.Center }) {
                Column()
                  .width(this.px(64))
                  .height(this.px(64))
                  .borderRadius(this.px(32))
                  .backgroundColor(this.muTint(index))
                Text(this.wordFirst(artist))
                  .fontSize(this.px(24))
                  .fontColor('#FFFFFF')
                  .fontFamily(TNT_FONT_FAMILY)
              }
              .width(this.px(64))
              .height(this.px(64))
              Text(artist)
                .fontSize(this.px(11.5))
                .fontColor(MU_INK)
                .fontFamily(TNT_FONT_FAMILY)
                .maxLines(1)
            }
            .width('100%')
            .padding({ top: this.px(14), bottom: this.px(10) })
            .onClick(() => this.notify('艺术家详情尚未接入'))
          }
        }, (artist: string) => artist)
      }
      .columnsTemplate('1fr 1fr 1fr')
      .columnsGap(this.px(4))
      .rowsGap(this.px(2))
      .width('100%')
      .padding({ left: this.px(12), right: this.px(12) })
    }
    .layoutWeight(1)
    .scrollBar(BarState.Off)
    .align(Alignment.Top)
  }

  @Builder
  private smMusicAlbums() {
    Scroll() {
      Grid() {
        ForEach(this.smSongs(), (song: SmSong, index: number) => {
          GridItem() {
            Column({ space: this.px(6) }) {
              Stack({ alignContent: Alignment.Center }) {
                Column()
                  .width('100%')
                  .aspectRatio(1)
                  .borderRadius(this.px(5))
                  .linearGradient({ angle: 135, colors: [[this.muTint(index), 0.0], ['#FFFFFF00', 1.0]] })
                Text('♪')
                  .fontSize(this.px(30))
                  .fontColor('#B3FFFFFF')
                  .fontFamily(TNT_FONT_FAMILY)
              }
              .width('100%')
              .clip(true)
              Text(song.album)
                .fontSize(this.px(11.5))
                .fontColor(MU_INK)
                .fontFamily(TNT_FONT_FAMILY)
                .maxLines(1)
              Text(song.artist)
                .fontSize(this.px(9.5))
                .fontColor(MU_SUB)
                .fontFamily(TNT_FONT_FAMILY)
                .maxLines(1)
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }
        }, (song: SmSong) => `${song.album}`)
      }
      .columnsTemplate('1fr 1fr')
      .columnsGap(this.px(12))
      .rowsGap(this.px(12))
      .width('100%')
      .padding({ left: this.px(14), right: this.px(14), top: this.px(12) })
    }
    .layoutWeight(1)
    .scrollBar(BarState.Off)
    .align(Alignment.Top)
  }

  @Builder
  private smMusicBar() {
    Row({ space: this.px(10) }) {
      Stack({ alignContent: Alignment.Center }) {
        Column()
          .width(this.px(40))
          .height(this.px(40))
          .borderRadius(this.px(4))
          .linearGradient({ angle: 135, colors: [[this.muTint(this.muSong), 0.0], ['#FFFFFF00', 1.0]] })
        Text('♪')
          .fontSize(this.px(18))
          .fontColor('#CCFFFFFF')
          .fontFamily(TNT_FONT_FAMILY)
      }
      .width(this.px(40))
      .height(this.px(40))

      Column({ space: this.px(2) }) {
        Text(this.smSongs()[this.muSong].title)
          .fontSize(this.px(12))
          .fontColor(MU_INK)
          .fontFamily(TNT_FONT_FAMILY)
          .maxLines(1)
        Text(this.smSongs()[this.muSong].artist)
          .fontSize(this.px(9.5))
          .fontColor(MU_SUB)
          .fontFamily(TNT_FONT_FAMILY)
          .maxLines(1)
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .onClick(() => { this.muScreen = true; })

      Text(this.muPlaying ? '❚❚' : '▶')
        .fontSize(this.px(15))
        .fontColor(MU_INK)
        .fontFamily(TNT_FONT_FAMILY)
        .width(this.px(34))
        .height(this.px(34))
        .textAlign(TextAlign.Center)
        .onClick(() => { this.muPlaying = !this.muPlaying; })
      Text('▶▶')
        .fontSize(this.px(11))
        .fontColor(MU_INK)
        .fontFamily(TNT_FONT_FAMILY)
        .width(this.px(34))
        .height(this.px(34))
        .textAlign(TextAlign.Center)
        .onClick(() => {
          this.muSong = (this.muSong + 1) % this.smSongs().length;
          this.muProgress = 0;
          this.muPlaying = true;
        })
    }
    .width('100%')
    .height(this.px(56))
    .padding({ left: this.px(12), right: this.px(8) })
    .backgroundColor('#FAFAFA')
    .border({ width: { top: 1 }, color: SM_LINE })
  }

  @Builder
  private smMusicNowPlaying() {
    Column() {
      Stack({ alignContent: Alignment.Center }) {
        Column()
          .width(this.px(220))
          .height(this.px(220))
          .borderRadius(this.px(8))
          .linearGradient({ angle: 145, colors: [[this.muTint(this.muSong), 0.0], ['#FFF4E0', 1.0]] })
          .shadow({ radius: 18, color: '#33000000', offsetX: 0, offsetY: 8 })
        Text('♪')
          .fontSize(this.px(74))
          .fontColor('#66FFFFFF')
          .fontFamily(TNT_FONT_FAMILY)
      }
      .width('100%')
      .margin({ top: this.px(20) })

      Text(this.smSongs()[this.muSong].title)
        .fontSize(this.px(19))
        .fontColor(MU_INK)
        .fontFamily(TNT_FONT_FAMILY)
        .margin({ top: this.px(18) })
      Text(`${this.smSongs()[this.muSong].artist} · ${this.smSongs()[this.muSong].album}`)
        .fontSize(this.px(11))
        .fontColor(MU_SUB)
        .fontFamily(TNT_FONT_FAMILY)
        .margin({ top: this.px(4) })

      Row({ space: this.px(10) }) {
        Text(this.muElapsed(this.smSongs()[this.muSong], this.muProgress))
          .fontSize(this.px(9))
          .fontColor(MU_SUB)
          .fontFamily(TNT_FONT_FAMILY)
        Stack({ alignContent: Alignment.Start }) {
          Column()
            .width('100%')
            .height(this.px(2))
            .backgroundColor('#E0E0E0')
          Column()
            .width(`${this.muProgress}%`)
            .height(this.px(2))
            .backgroundColor(MU_ACCENT)
        }
        .layoutWeight(1)
        .height(this.px(2))
        Text(this.smSongs()[this.muSong].duration)
          .fontSize(this.px(9))
          .fontColor(MU_SUB)
          .fontFamily(TNT_FONT_FAMILY)
      }
      .width('100%')
      .padding({ left: this.px(30), right: this.px(30), top: this.px(20) })

      Row({ space: this.px(34) }) {
        Text('↺')
          .fontSize(this.px(18))
          .fontColor('#8A8A8A')
          .fontFamily(TNT_FONT_FAMILY)
          .width(this.px(40))
          .height(this.px(40))
          .textAlign(TextAlign.Center)
          .onClick(() => this.notify('单曲循环尚未接入'))
        Text('◀◀')
          .fontSize(this.px(12))
          .fontColor(MU_INK)
          .fontFamily(TNT_FONT_FAMILY)
          .width(this.px(44))
          .height(this.px(44))
          .textAlign(TextAlign.Center)
          .onClick(() => {
            this.muSong = (this.muSong + this.smSongs().length - 1) % this.smSongs().length;
            this.muProgress = 0;
          })
        Stack({ alignContent: Alignment.Center }) {
          Column()
            .width(this.px(56))
            .height(this.px(56))
            .borderRadius(this.px(28))
            .backgroundColor(MU_ACCENT)
          Text(this.muPlaying ? '❚❚' : '▶')
            .fontSize(this.px(19))
            .fontColor('#FFFFFF')
            .fontFamily(TNT_FONT_FAMILY)
        }
        .width(this.px(56))
        .height(this.px(56))
        .onClick(() => { this.muPlaying = !this.muPlaying; })
        Text('▶▶')
          .fontSize(this.px(12))
          .fontColor(MU_INK)
          .fontFamily(TNT_FONT_FAMILY)
          .width(this.px(44))
          .height(this.px(44))
          .textAlign(TextAlign.Center)
          .onClick(() => {
            this.muSong = (this.muSong + 1) % this.smSongs().length;
            this.muProgress = 0;
            this.muPlaying = true;
          })
        Text('≡')
          .fontSize(this.px(18))
          .fontColor('#8A8A8A')
          .fontFamily(TNT_FONT_FAMILY)
          .width(this.px(40))
          .height(this.px(40))
          .textAlign(TextAlign.Center)
          .onClick(() => this.notify('播放列表尚未接入'))
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
      .margin({ top: this.px(18) })

      Column({ space: this.px(7) }) {
        Text('故事的小黄花')
          .fontSize(this.px(11.5))
          .fontColor('#B7B7B7')
          .fontFamily(TNT_FONT_FAMILY)
        Text('从出生那年就飘着')
          .fontSize(this.px(11.5))
          .fontColor(MU_INK)
          .fontFamily(TNT_FONT_FAMILY)
        Text('童年的荡秋千')
          .fontSize(this.px(11.5))
          .fontColor('#B7B7B7')
          .fontFamily(TNT_FONT_FAMILY)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Center)
      .margin({ top: this.px(24) })

      Blank()

      Text('示例曲目与歌词仅用于界面演示；本镜像未包含音频解码与音乐库，进度为界面状态。版式与配色取自 MusicPlayer.apk。')
        .fontSize(this.px(9))
        .fontColor(SM_CHEV)
        .fontFamily(TNT_FONT_FAMILY)
        .lineHeight(this.px(13))
        .width('100%')
        .textAlign(TextAlign.Center)
        .padding({ left: this.px(24), right: this.px(24), bottom: this.px(10) })
    }
    .width('100%')
    .layoutWeight(1)
    .padding({ top: this.px(2) })
  }

  private clockHourAngle(): number {
    const parts = this.clock.split(':');
    const hour = Number(parts[0]) || 0;
    const minute = Number(parts[1]) || 0;
    return ((hour % 12) + minute / 60) * 30;
  }

  private clockMinuteAngle(): number {
    const parts = this.clock.split(':');
    return (Number(parts[1]) || 0) * 6;
  }

  private tapAlarm(index: number): void {
    const next: SmAlarm[] = [];
    for (let i = 0; i < this.clkAlarms.length; i++) {
      const alarm = this.clkAlarms[i];
      next.push({
        time: alarm.time, label: alarm.label, repeat: alarm.repeat,
        on: i === index ? !alarm.on : alarm.on
      });
    }
    this.clkAlarms = next;
  }

  private addAlarm(): void {
    const next: SmAlarm[] = this.clkAlarms.slice();
    next.push({ time: '08:00', label: '闹钟', repeat: '仅一次', on: true });
    this.clkAlarms = next;
  }

  private cityTime(offset: number): string {
    const now = new Date();
    const utcMs = now.getTime() + now.getTimezoneOffset() * 60000;
    const city = new Date(utcMs + offset * 3600000);
    return `${this.pad(city.getHours())}:${this.pad(city.getMinutes())}`;
  }

  private stopwatchText(): string {
    return `${this.pad(Math.floor(this.swSec / 60))}:${this.pad(this.swSec % 60)}`;
  }

  private timerText(): string {
    return `${this.pad(Math.floor(this.tmRemain / 60))}:${this.pad(this.tmRemain % 60)}`;
  }

  @Builder
  private smClockPage() {
    Column() {
      Column() {
        Stack({ alignContent: Alignment.Center }) {
          Column()
            .width(this.px(228))
            .height(this.px(228))
            .borderRadius(this.px(114))
            .backgroundColor('#FFFFFF')
            .border({ width: 2, color: '#141414' })
            .shadow({ radius: 10, color: '#14000000', offsetX: 0, offsetY: 4 })

          ForEach([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11], (tick: number) => {
            Stack({ alignContent: Alignment.Top }) {
              Column()
                .width(this.px(tick % 3 === 0 ? 3 : 2))
                .height(this.px(tick % 3 === 0 ? 12 : 8))
                .backgroundColor('#141414')
                .margin({ top: this.px(12) })
            }
            .width(this.px(228))
            .height(this.px(228))
            .rotate({ angle: tick * 30 })
          }, (tick: number) => `${tick}`)

          Stack({ alignContent: Alignment.Center }) {
            Column()
              .width(this.px(4))
              .height(this.px(52))
              .borderRadius(this.px(2))
              .backgroundColor('#141414')
              .offset({ y: this.px(-26 + 0) })
          }
          .width(this.px(228))
          .height(this.px(228))
          .rotate({ angle: this.clockHourAngle() })
          .clip(false)

          Stack({ alignContent: Alignment.Center }) {
            Column()
              .width(this.px(2))
              .height(this.px(80))
              .borderRadius(this.px(1))
              .backgroundColor('#141414')
              .offset({ y: this.px(-40) })
          }
          .width(this.px(228))
          .height(this.px(228))
          .rotate({ angle: this.clockMinuteAngle() })
          .clip(false)

          Column()
            .width(this.px(8))
            .height(this.px(8))
            .borderRadius(this.px(4))
            .backgroundColor('#141414')
        }
        .width(this.px(228))
        .height(this.px(228))

        Text(this.date)
          .fontSize(this.px(11))
          .fontColor('#727272')
          .fontFamily(TNT_FONT_FAMILY)
          .margin({ top: this.px(12) })
      }
      .width('100%')
      .padding({ top: this.px(14), bottom: this.px(10) })
      .alignItems(HorizontalAlign.Center)

      Column() {
        if (this.clkTab === 'alarm') {
          this.smClockAlarms()
        } else if (this.clkTab === 'world') {
          this.smClockWorld()
        } else if (this.clkTab === 'stopwatch') {
          this.smClockStopwatch()
        } else {
          this.smClockTimer()
        }
      }
      .width('100%')
      .layoutWeight(1)

      Row() {
        this.smClockTab('alarm', '闹钟')
        this.smClockTab('world', '世界时钟')
        this.smClockTab('stopwatch', '秒表')
        this.smClockTab('timer', '计时器')
      }
      .width('100%')
      .height(this.px(50))
      .backgroundColor('#FFFFFF')
      .border({ width: { top: 1 }, color: '#E8E8E8' })
    }
    .width('100%')
    .layoutWeight(1)
    .backgroundColor('#FFFFFF')
  }

  @Builder
  private smClockTab(key: string, label: string) {
    Column({ space: this.px(3) }) {
      Text(label)
        .fontSize(this.px(11))
        .fontWeight(this.clkTab === key ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.clkTab === key ? '#5079D9' : '#727272')
        .fontFamily(TNT_FONT_FAMILY)
      Column()
        .width(this.px(26))
        .height(this.px(2))
        .borderRadius(1)
        .backgroundColor(this.clkTab === key ? '#5079D9' : Color.Transparent)
    }
    .layoutWeight(1)
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .onClick(() => { this.clkTab = key; })
  }

  @Builder
  private smClockAlarms() {
    Scroll() {
      Column() {
        Column() {
          if (this.clkAlarms.length === 0) {
            Text('无闹钟')
              .fontSize(this.px(12))
              .fontColor('#CACACA')
              .fontFamily(TNT_FONT_FAMILY)
              .padding({ top: this.px(20), bottom: this.px(20) })
          }
          ForEach(this.clkAlarms, (alarm: SmAlarm, index: number) => {
            Column() {
              Row() {
                Column({ space: this.px(2) }) {
                  Text(alarm.time)
                    .fontSize(this.px(26))
                    .fontWeight(FontWeight.Lighter)
                    .fontColor(alarm.on ? '#333333' : '#BABABA')
                    .fontFamily(TNT_FONT_FAMILY)
                  Text(`${alarm.label} · ${alarm.repeat}`)
                    .fontSize(this.px(10))
                    .fontColor('#8A8A8A')
                    .fontFamily(TNT_FONT_FAMILY)
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                Stack({ alignContent: alarm.on ? Alignment.End : Alignment.Start }) {
                  Row()
                    .width(this.px(38))
                    .height(this.px(22))
                    .borderRadius(this.px(11))
                    .backgroundColor(alarm.on ? '#5079D9' : '#E8E8E9')
                  Column()
                    .width(this.px(20))
                    .height(this.px(20))
                    .borderRadius(this.px(10))
                    .backgroundColor('#FFFFFF')
                    .margin(this.px(1))
                    .shadow({ radius: 2, color: '#33000000', offsetX: 0, offsetY: 1 })
                }
                .width(this.px(38))
                .height(this.px(22))
                .onClick(() => this.tapAlarm(index))
              }
              .width('100%')
              .height(this.px(62))
              .padding({ left: this.px(16), right: this.px(16) })

              Column()
                .width('100%')
                .height(1)
                .backgroundColor('#F1F1F1')
                .margin({ left: this.px(16) })
            }
            .width('100%')
          }, (alarm: SmAlarm) => `${alarm.time}-${alarm.label}`)

          Row() {
            Text('+  添加闹钟')
              .fontSize(this.px(12))
              .fontColor('#5079D9')
              .fontFamily(TNT_FONT_FAMILY)
            Blank()
          }
          .width('100%')
          .height(this.px(46))
          .padding({ left: this.px(16) })
          .onClick(() => this.addAlarm())
        }
        .width('100%')
        .backgroundColor('#FFFFFF')
        .borderRadius(this.px(7))
        .margin({ left: this.px(12), right: this.px(12), top: this.px(4) })

        Text('版式取自 ClockSmartisan.apk：白色表盘、黑色指针、底部四页签（闹钟 / 世界时钟 / 秒表 / 计时器），空态文案「无闹钟」。闹钟仅演示开关状态，不会真实响铃。')
          .fontSize(this.px(9))
          .fontColor(SM_CHEV)
          .fontFamily(TNT_FONT_FAMILY)
          .lineHeight(this.px(13))
          .padding({ left: this.px(16), right: this.px(16), top: this.px(12), bottom: this.px(12) })
      }
      .width('100%')
    }
    .layoutWeight(1)
    .scrollBar(BarState.Off)
    .align(Alignment.Top)
  }

  @Builder
  private smClockWorld() {
    Column() {
      ForEach([
        ['北京', '8'], ['纽约', '-5'], ['伦敦', '0'], ['东京', '9'], ['洛杉矶', '-8']
      ], (row: string[], index: number) => {
        Column() {
          Row() {
            Column({ space: this.px(2) }) {
              Text(row[0])
                .fontSize(this.px(13))
                .fontColor('#333333')
                .fontFamily(TNT_FONT_FAMILY)
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
            Text(this.cityTime(Number(row[1])))
              .fontSize(this.px(22))
              .fontWeight(FontWeight.Lighter)
              .fontColor('#333333')
              .fontFamily(TNT_FONT_FAMILY)
          }
          .width('100%')
          .height(this.px(56))
          .padding({ left: this.px(16), right: this.px(16) })

          if (index < 4) {
            Column()
              .width('100%')
              .height(1)
              .backgroundColor('#F1F1F1')
              .margin({ left: this.px(16) })
          }
        }
        .width('100%')
      }, (row: number[]) => `${row[0]}`)

      Text('城市时间按 UTC 偏移换算，不依赖网络。')
        .fontSize(this.px(9))
        .fontColor(SM_CHEV)
        .fontFamily(TNT_FONT_FAMILY)
        .padding({ left: this.px(16), top: this.px(10) })

      Blank()
    }
    .width('100%')
    .layoutWeight(1)
    .backgroundColor('#FFFFFF')
    .borderRadius(this.px(7))
    .margin({ left: this.px(12), right: this.px(12), top: this.px(4) })
  }

  @Builder
  private smClockStopwatch() {
    Column() {
      Text(this.stopwatchText())
        .fontSize(this.px(50))
        .fontWeight(FontWeight.Lighter)
        .fontColor('#333333')
        .fontFamily(TNT_FONT_FAMILY)
        .margin({ top: this.px(22) })

      Row({ space: this.px(26) }) {
        Button('复位')
          .fontSize(this.px(12))
          .fontColor('#444444')
          .backgroundColor('#EFEFEF')
          .height(this.px(42))
          .borderRadius(this.px(21))
          .width(this.px(92))
          .enabled(!this.swRunning)
          .opacity(this.swRunning ? 0.4 : 1)
          .onClick(() => {
            this.swSec = 0;
            this.swLaps = [];
          })
        Button(this.swRunning ? '暂停' : '启动')
          .fontSize(this.px(12))
          .fontColor('#FFFFFF')
          .backgroundColor(this.swRunning ? '#CA4549' : '#5079D9')
          .height(this.px(42))
          .borderRadius(this.px(21))
          .width(this.px(92))
          .onClick(() => { this.swRunning = !this.swRunning; })
        Button('计次')
          .fontSize(this.px(12))
          .fontColor('#444444')
          .backgroundColor('#EFEFEF')
          .height(this.px(42))
          .borderRadius(this.px(21))
          .width(this.px(92))
          .enabled(this.swRunning)
          .opacity(this.swRunning ? 1 : 0.4)
          .onClick(() => {
            const next = this.swLaps.slice();
            next.push(this.swSec);
            this.swLaps = next;
          })
      }
      .margin({ top: this.px(18) })

      Scroll() {
        Column() {
          ForEach(this.swLaps, (lap: number, index: number) => {
            Row() {
              Text(`计次 ${index + 1}`)
                .fontSize(this.px(11.5))
                .fontColor('#727272')
                .fontFamily(TNT_FONT_FAMILY)
              Blank()
              Text(`${this.pad(Math.floor(lap / 60))}:${this.pad(lap % 60)}`)
                .fontSize(this.px(11.5))
                .fontColor('#333333')
                .fontFamily(TNT_FONT_FAMILY)
            }
            .width('100%')
            .height(this.px(36))
            .padding({ left: this.px(24), right: this.px(24) })
          }, (lap: number, index: number) => `${index}`)
        }
        .width('100%')
        .padding({ top: this.px(8) })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .align(Alignment.Top)

      Text('秒表按整秒计时；版式与按钮配色取自 ClockSmartisan.apk（#5079D9 高亮）。')
        .fontSize(this.px(9))
        .fontColor(SM_CHEV)
        .fontFamily(TNT_FONT_FAMILY)
        .padding({ left: this.px(16), right: this.px(16), bottom: this.px(8) })
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  private smClockTimer() {
    Column() {
      Text(this.timerText())
        .fontSize(this.px(50))
        .fontWeight(FontWeight.Lighter)
        .fontColor('#333333')
        .fontFamily(TNT_FONT_FAMILY)
        .margin({ top: this.px(24) })

      Row({ space: this.px(18) }) {
        Button('−1 分钟')
          .fontSize(this.px(11))
          .fontColor('#444444')
          .backgroundColor('#EFEFEF')
          .height(this.px(34))
          .borderRadius(this.px(17))
          .onClick(() => {
            if (!this.tmRunning && this.tmRemain > 60) {
              this.tmRemain -= 60;
              this.tmMinutes = Math.max(0, this.tmMinutes - 1);
            }
          })
        Button('+1 分钟')
          .fontSize(this.px(11))
          .fontColor('#444444')
          .backgroundColor('#EFEFEF')
          .height(this.px(34))
          .borderRadius(this.px(17))
          .onClick(() => {
            if (!this.tmRunning) {
              this.tmRemain += 60;
              this.tmMinutes += 1;
            }
          })
      }
      .margin({ top: this.px(14) })

      Row({ space: this.px(18) }) {
        Button('复位')
          .fontSize(this.px(12))
          .fontColor('#444444')
          .backgroundColor('#EFEFEF')
          .height(this.px(42))
          .borderRadius(this.px(21))
          .width(this.px(100))
          .onClick(() => {
            this.tmRunning = false;
            this.tmRemain = this.tmMinutes * 60;
          })
        Button(this.tmRunning ? '暂停' : '开始')
          .fontSize(this.px(12))
          .fontColor('#FFFFFF')
          .backgroundColor('#5079D9')
          .height(this.px(42))
          .borderRadius(this.px(21))
          .width(this.px(100))
          .onClick(() => {
            if (this.tmRemain === 0) {
              this.tmRemain = this.tmMinutes * 60;
            }
            this.tmRunning = !this.tmRunning;
          })
      }
      .margin({ top: this.px(12) })

      Text('计时结束会弹出系统提示；版式取自 ClockSmartisan.apk 计时器页。')
        .fontSize(this.px(9))
        .fontColor(SM_CHEV)
        .fontFamily(TNT_FONT_FAMILY)
        .padding({ left: this.px(16), right: this.px(16), top: this.px(20) })

      Blank()
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  private smWeatherPage() {
    Column() {
      Row() {
        Text('北京')
          .fontSize(this.px(15))
          .fontColor(WX_INK)
          .fontFamily(TNT_FONT_FAMILY)
        Blank()
        Text('×')
          .fontSize(this.px(22))
          .fontColor('#66000000')
          .fontFamily(TNT_FONT_FAMILY)
          .width(this.px(40))
          .height(this.px(40))
          .textAlign(TextAlign.Center)
          .onClick(() => this.closeSmartisan())
      }
      .width('100%')
      .height(this.px(46))
      .padding({ left: this.px(18), right: this.px(6) })

      Scroll() {
        Column() {
          Row() {
            Column({ space: this.px(4) }) {
              Text('晴')
                .fontSize(this.px(15))
                .fontColor(WX_SUB)
                .fontFamily(TNT_FONT_FAMILY)
              Text('18°')
                .fontSize(this.px(72))
                .fontWeight(FontWeight.Lighter)
                .fontColor(WX_INK)
                .fontFamily(TNT_FONT_FAMILY)
              Text('最高 20°  最低 6°')
                .fontSize(this.px(10.5))
                .fontColor(WX_SUB)
                .fontFamily(TNT_FONT_FAMILY)
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
            Column({ space: this.px(3) }) {
              Text('空气质量')
                .fontSize(this.px(9.5))
                .fontColor(WX_SUB)
                .fontFamily(TNT_FONT_FAMILY)
              Text('优 32')
                .fontSize(this.px(15))
                .fontColor('#4A9E5C')
                .fontFamily(TNT_FONT_FAMILY)
              Text('体感 17° · 湿度 46%')
                .fontSize(this.px(9.5))
                .fontColor(WX_SUB)
                .fontFamily(TNT_FONT_FAMILY)
            }
            .alignItems(HorizontalAlign.End)
            .padding({ top: this.px(26) })
          }
          .width('100%')
          .padding({ left: this.px(20), right: this.px(20), top: this.px(10) })
          .alignItems(VerticalAlign.Top)

          Column() {
            Row() {
              ForEach([['现在', '18°'], ['11时', '19°'], ['12时', '20°'], ['13时', '20°'], ['14时', '19°'], ['15时', '18°'], ['16时', '17°'], ['17时', '15°']], (hour: string[]) => {
                Column({ space: this.px(8) }) {
                  Text(hour[0])
                    .fontSize(this.px(9.5))
                    .fontColor(WX_SUB)
                    .fontFamily(TNT_FONT_FAMILY)
                  Column()
                    .width(this.px(12))
                    .height(this.px(12))
                    .borderRadius(this.px(6))
                    .backgroundColor('#F2C15A')
                  Text(hour[1])
                    .fontSize(this.px(11))
                    .fontColor(WX_INK)
                    .fontFamily(TNT_FONT_FAMILY)
                }
                .layoutWeight(1)
                .height(this.px(64))
                .justifyContent(FlexAlign.Center)
              }, (hour: string[]) => `${hour[0]}`)
            }
            .width('100%')
            .backgroundColor('#CCFFFFFF')
            .borderRadius(this.px(9))
            .padding({ left: this.px(4), right: this.px(4), top: this.px(4), bottom: this.px(4) })
          }
          .width('100%')
          .padding({ left: this.px(16), right: this.px(16), top: this.px(22) })

          Column() {
            this.smWeatherDay('今天', '晴', '20°', '6°', '0')
            this.smWeatherDay('明天', '多云', '17°', '8°', '1')
            this.smWeatherDay('周五', '小雨', '13°', '7°', '2')
            this.smWeatherDay('周六', '阴', '11°', '5°', '3')
            this.smWeatherDay('周日', '晴', '15°', '4°', '4')
          }
          .width('100%')
          .backgroundColor('#CCFFFFFF')
          .borderRadius(this.px(9))
          .margin({ left: this.px(16), right: this.px(16), top: this.px(14) })

          Text('天气数据为界面示例；本镜像未接入天气服务。版式与色阶取自 WeatherSmartisan.apk（#9A000000 正文 / #66000000 辅助，最高温红、最低温灰）。')
            .fontSize(this.px(9))
            .fontColor(WX_SUB)
            .fontFamily(TNT_FONT_FAMILY)
            .lineHeight(this.px(13))
            .width('100%')
            .padding({ left: this.px(18), right: this.px(18), top: this.px(12), bottom: this.px(14) })
        }
        .width('100%')
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .align(Alignment.Top)
    }
    .width('100%')
    .layoutWeight(1)
    .linearGradient({ angle: 180, colors: [['#DCE9F5', 0.0], ['#F7F9FB', 0.7], ['#FFFFFF', 1.0]] })
  }

  @Builder
  private smWeatherDay(label: string, condition: string, high: string, low: string, key: string) {
    Row() {
      Text(label)
        .fontSize(this.px(12))
        .fontColor(WX_INK)
        .fontFamily(TNT_FONT_FAMILY)
        .width(this.px(48))
      Column()
        .width(this.px(11))
        .height(this.px(11))
        .borderRadius(this.px(6))
        .backgroundColor(condition === '晴' ? '#F2C15A' : (condition === '小雨' ? '#8FB3D9' : '#C9D2DA'))
      Text(condition)
        .fontSize(this.px(11))
        .fontColor(WX_SUB)
        .fontFamily(TNT_FONT_FAMILY)
        .layoutWeight(1)
        .padding({ left: this.px(8) })
      Text(high)
        .fontSize(this.px(12))
        .fontColor(WX_HI)
        .fontFamily(TNT_FONT_FAMILY)
        .width(this.px(38))
        .textAlign(TextAlign.End)
      Text(low)
        .fontSize(this.px(12))
        .fontColor(WX_SUB)
        .fontFamily(TNT_FONT_FAMILY)
        .width(this.px(38))
        .textAlign(TextAlign.End)
    }
    .width('100%')
    .height(this.px(44))
    .padding({ left: this.px(16), right: this.px(16) })
    .border({ width: { bottom: key === '4' ? 0 : 1 }, color: '#1AE5E5E6' })
  }

  private calMonthDate(): Date {
    const now = new Date();
    return new Date(now.getFullYear(), now.getMonth() + this.calOffset, 1);
  }

  private calTitle(): string {
    const date = this.calMonthDate();
    return `${date.getFullYear()}年${date.getMonth() + 1}月`;
  }

  private calCells(): number[] {
    const date = this.calMonthDate();
    const first = date.getDay();
    const days = new Date(date.getFullYear(), date.getMonth() + 1, 0).getDate();
    const cells: number[] = [];
    for (let i = 0; i < first; i++) {
      cells.push(0);
    }
    for (let day = 1; day <= days; day++) {
      cells.push(day);
    }
    while (cells.length % 7 !== 0) {
      cells.push(0);
    }
    return cells;
  }

  private calIsToday(day: number): boolean {
    const now = new Date();
    return this.calOffset === 0 && day === now.getDate();
  }

  @Builder
  private smCalendarPage() {
    Column() {
      Row() {
        Text(this.calTitle())
          .fontSize(this.px(16))
          .fontColor('#333333')
          .fontFamily(TNT_FONT_FAMILY)
        Blank()
        Text('‹')
          .fontSize(this.px(24))
          .fontColor('#666666')
          .fontFamily(TNT_FONT_FAMILY)
          .width(this.px(34))
          .height(this.px(34))
          .textAlign(TextAlign.Center)
          .onClick(() => {
            this.calOffset -= 1;
            this.calSel = 1;
          })
        Text('›')
          .fontSize(this.px(24))
          .fontColor('#666666')
          .fontFamily(TNT_FONT_FAMILY)
          .width(this.px(34))
          .height(this.px(34))
          .textAlign(TextAlign.Center)
          .onClick(() => {
            this.calOffset += 1;
            this.calSel = 1;
          })
        Text('今天')
          .fontSize(this.px(11))
          .fontColor('#D03A34')
          .fontFamily(TNT_FONT_FAMILY)
          .height(this.px(34))
          .padding({ left: this.px(8), right: this.px(4) })
          .onClick(() => {
            this.calOffset = 0;
            this.calSel = new Date().getDate();
          })
      }
      .width('100%')
      .height(this.px(46))
      .padding({ left: this.px(16), right: this.px(10) })

      Row() {
        ForEach(['日', '一', '二', '三', '四', '五', '六'], (week: string) => {
          Text(week)
            .fontSize(this.px(10))
            .fontColor('#999999')
            .fontFamily(TNT_FONT_FAMILY)
            .layoutWeight(1)
            .textAlign(TextAlign.Center)
        }, (week: string) => week)
      }
      .width('100%')
      .height(this.px(26))

      Grid() {
        ForEach(this.calCells(), (day: number, index: number) => {
          GridItem() {
            Stack({ alignContent: Alignment.Center }) {
              if (day !== 0 && (day === this.calSel || this.calIsToday(day))) {
                Column()
                  .width(this.px(30))
                  .height(this.px(30))
                  .borderRadius(this.px(15))
                  .backgroundColor(day === this.calSel ? '#D03A34' : Color.Transparent)
                  .border({ width: day === this.calSel ? 0 : 1, color: '#D03A34' })
              }
              Text(day === 0 ? '' : `${day}`)
                .fontSize(this.px(13))
                .fontColor(day === this.calSel ? '#FFFFFF' : (this.calIsToday(day) ? '#D03A34' : '#444444'))
                .fontFamily(TNT_FONT_FAMILY)
            }
            .width('100%')
            .height(this.px(40))
            .onClick(() => {
              if (day !== 0) {
                this.calSel = day;
              }
            })
          }
        }, (day: number, index: number) => `${index}-${day}`)
      }
      .columnsTemplate('1fr 1fr 1fr 1fr 1fr 1fr 1fr')
      .rowsGap(this.px(2))
      .width('100%')
      .height(this.px(252))
      .padding({ left: this.px(10), right: this.px(10) })

      Column() {
        this.smSectionTitle('日程')
        Column() {
          this.smCalendarEvent('09:30', '产品评审', '会议室 A · 示例日程')
          this.smCalendarEvent('14:00', '和设计对稿', 'TNT 工作站 · 示例日程')
        }
        .width('100%')
        .backgroundColor(SM_CARD)
        .borderRadius(this.px(7))
        .margin({ left: this.px(12), right: this.px(12) })
      }
      .width('100%')
      .padding({ top: this.px(14) })

      Text('日历按系统日期计算；日程为界面示例，未接入日历数据库。配色沿用锤子日历的红色选中态 #D03A34。')
        .fontSize(this.px(9))
        .fontColor(SM_CHEV)
        .fontFamily(TNT_FONT_FAMILY)
        .lineHeight(this.px(13))
        .width('100%')
        .padding({ left: this.px(16), right: this.px(16), top: this.px(12) })

      Blank()
    }
    .width('100%')
    .layoutWeight(1)
    .backgroundColor('#FFFFFF')
  }

  @Builder
  private smCalendarEvent(time: string, title: string, sub: string) {
    Row({ space: this.px(12) }) {
      Text(time)
        .fontSize(this.px(11))
        .fontColor('#D03A34')
        .fontFamily(TNT_FONT_FAMILY)
        .width(this.px(44))
      Column({ space: this.px(2) }) {
        Text(title)
          .fontSize(this.px(12.5))
          .fontColor('#333333')
          .fontFamily(TNT_FONT_FAMILY)
        Text(sub)
          .fontSize(this.px(9.5))
          .fontColor('#999999')
          .fontFamily(TNT_FONT_FAMILY)
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height(this.px(54))
    .padding({ left: this.px(14), right: this.px(14) })
  }

  @Builder
  private smRecorderPage() {
    Column() {
      Column({ space: this.px(14) }) {
        Text(this.recOn ? '正在录音' : '点击开始录音')
          .fontSize(this.px(11))
          .fontColor(this.recOn ? '#D44D44' : SM_SUB)
          .fontFamily(TNT_FONT_FAMILY)
          .margin({ top: this.px(26) })

        Text(`${this.pad(Math.floor(this.recSec / 60))}:${this.pad(this.recSec % 60)}`)
          .fontSize(this.px(46))
          .fontWeight(FontWeight.Lighter)
          .fontColor('#333333')
          .fontFamily(TNT_FONT_FAMILY)

        Row({ space: this.px(3) }) {
          ForEach([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23], (bar: number) => {
            Column()
              .width(this.px(3))
              .height(this.px(this.recOn ? 8 + (bar * 7) % 26 : 4 + (bar * 5) % 12))
              .borderRadius(this.px(2))
              .backgroundColor(this.recOn ? '#D44D44' : '#C9C9C9')
          }, (bar: number) => `${bar}`)
        }
        .width('100%')
        .height(this.px(40))
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Center)

        Stack({ alignContent: Alignment.Center }) {
          Column()
            .width(this.px(72))
            .height(this.px(72))
            .borderRadius(this.px(36))
            .backgroundColor(this.recOn ? '#D44D44' : '#F2F2F2')
            .border({ width: this.recOn ? 0 : 1, color: '#DADADA' })
          Column()
            .width(this.px(this.recOn ? 24 : 30))
            .height(this.px(this.recOn ? 24 : 30))
            .borderRadius(this.px(this.recOn ? 6 : 15))
            .backgroundColor(this.recOn ? '#FFFFFF' : '#D44D44')
        }
        .width(this.px(72))
        .height(this.px(72))
        .onClick(() => {
          if (this.recOn) {
            this.recOn = false;
            if (this.recSec > 0) {
              const next: SmRecording[] = [{
                name: `录音 ${this.recList.length + 1}`,
                duration: `${this.pad(Math.floor(this.recSec / 60))}:${this.pad(this.recSec % 60)}`,
                time: '刚刚'
              }];
              for (const item of this.recList) {
                next.push(item);
              }
              this.recList = next;
            }
            this.recSec = 0;
          } else {
            this.recSec = 0;
            this.recOn = true;
          }
        })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Center)

      Column() {
        this.smSectionTitle('录音')
        Column() {
          ForEach(this.recList, (item: SmRecording, index: number) => {
            Row({ space: this.px(12) }) {
              Stack({ alignContent: Alignment.Center }) {
                Column()
                  .width(this.px(30))
                  .height(this.px(30))
                  .borderRadius(this.px(15))
                  .backgroundColor('#F3F3F3')
                Text('▶')
                  .fontSize(this.px(10))
                  .fontColor('#666666')
                  .fontFamily(TNT_FONT_FAMILY)
              }
              .width(this.px(30))
              .height(this.px(30))
              Column({ space: this.px(2) }) {
                Text(item.name)
                  .fontSize(this.px(12.5))
                  .fontColor('#333333')
                  .fontFamily(TNT_FONT_FAMILY)
                Text(`${item.time} · ${item.duration}`)
                  .fontSize(this.px(9.5))
                  .fontColor('#999999')
                  .fontFamily(TNT_FONT_FAMILY)
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)
              Text('···')
                .fontSize(this.px(13))
                .fontColor('#B3B3B3')
                .fontFamily(TNT_FONT_FAMILY)
            }
            .width('100%')
            .height(this.px(54))
            .padding({ left: this.px(14), right: this.px(14) })
            .onClick(() => this.notify('播放录音尚未接入'))
          }, (item: SmRecording, index: number) => `${index}-${item.name}`)
        }
        .width('100%')
        .backgroundColor(SM_CARD)
        .borderRadius(this.px(7))
        .margin({ left: this.px(12), right: this.px(12) })
      }
      .width('100%')
      .padding({ top: this.px(10) })

      Text('当前镜像未接入麦克风采集，录音只演示界面与计时；版式取自录音机应用的红色录制键与波形条。')
        .fontSize(this.px(9))
        .fontColor(SM_CHEV)
        .fontFamily(TNT_FONT_FAMILY)
        .lineHeight(this.px(13))
        .width('100%')
        .padding({ left: this.px(16), right: this.px(16), top: this.px(12) })

      Blank()
    }
    .width('100%')
    .layoutWeight(1)
  }

  private smMails(): SmMail[] {
    return [
      {
        sender: '陈静', subject: '冬季版设计稿 v3', time: '10:20', unread: true, tint: '#C79BD9',
        snippet: '已按上次评审意见调整了图标网格与动效节奏，附件是最新的切图。',
        body: '你好：\n\n已按上次评审意见调整了图标网格与动效节奏。主要变化：\n\n1. 桌面图标改为 44dp 网格，间距统一为 12dp；\n2. 最小化动效补充了中间帧，收束更自然；\n3. 设置页的分组标题颜色调浅了一档。\n\n附件是最新的切图，有问题随时找我。\n\n陈静'
      },
      {
        sender: '王鹏', subject: '周末爬山集合时间', time: '昨天', unread: false, tint: '#D9A06E',
        snippet: '周六早上七点半在地铁站 A 口集合，记得带水和外套。',
        body: '周六早上七点半在地铁站 A 口集合。\n\n路线大概四小时，记得带水和外套。天气预报说晴，但山上风大。\n\n王鹏'
      },
      {
        sender: 'Smartisan 团队', subject: '关于 TNT 工作站的更新', time: '昨天', unread: false, tint: '#8FB9A8',
        snippet: '新版本优化了多窗口缩放与一步拖拽的响应速度。',
        body: '新版本优化了多窗口缩放与一步拖拽的响应速度，同时修复了部分场景下窗口位置错乱的问题。\n\n感谢你的反馈。'
      },
      {
        sender: '李娜', subject: '合同扫描件', time: '11月30日', unread: false, tint: '#7BA7D9',
        snippet: '扫描件已发到你邮箱，麻烦确认一下签字页。',
        body: '扫描件已发到你邮箱，麻烦确认一下签字页。\n\n如果没问题，我明天带纸质版过去。\n\n李娜'
      },
      {
        sender: '读书会', subject: '十二月书单', time: '11月28日', unread: false, tint: '#A7C97F',
        snippet: '这个月读《设计中的设计》和《人类简史》，月底线下聊。',
        body: '这个月读《设计中的设计》和《人类简史》。\n\n月底线下聊，地点还是老地方。'
      }
    ];
  }

  @Builder
  private smMailPage() {
    Column() {
      if (this.mailSel < 0) {
        this.smMailList()
      } else {
        this.smMailDetail()
      }
    }
    .width('100%')
    .layoutWeight(1)
    .transition(r3SlideX(-16))
  }

  @Builder
  private smMailList() {
    Column() {
      Scroll() {
        Column() {
          ForEach(this.smMails(), (mail: SmMail, index: number) => {
            Column() {
              Row({ space: this.px(12) }) {
                this.smAvatar(mail.sender, mail.tint, 38)
                Column({ space: this.px(3) }) {
                  Row() {
                    Text(mail.sender)
                      .fontSize(this.px(12))
                      .fontColor('#666666')
                      .fontFamily(TNT_FONT_FAMILY)
                      .maxLines(1)
                      .layoutWeight(1)
                    Text(mail.time)
                      .fontSize(this.px(9.5))
                      .fontColor('#999999')
                      .fontFamily(TNT_FONT_FAMILY)
                  }
                  .width('100%')
                  Text(mail.subject)
                    .fontSize(this.px(13))
                    .fontWeight(mail.unread ? FontWeight.Medium : FontWeight.Normal)
                    .fontColor('#222222')
                    .fontFamily(TNT_FONT_FAMILY)
                    .maxLines(1)
                  Text(mail.snippet)
                    .fontSize(this.px(10.5))
                    .fontColor('#999999')
                    .fontFamily(TNT_FONT_FAMILY)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)
                if (mail.unread) {
                  Column()
                    .width(this.px(7))
                    .height(this.px(7))
                    .borderRadius(this.px(4))
                    .backgroundColor(SM_ACCENT)
                    .margin({ top: this.px(4) })
                }
              }
              .width('100%')
              .height(this.px(76))
              .padding({ left: this.px(14), right: this.px(14) })
              .alignItems(VerticalAlign.Top)
              .padding({ top: this.px(12) })
              .onClick(() => { this.mailSel = index; })

              Column()
                .width('100%')
                .height(1)
                .backgroundColor(SM_LINE)
                .margin({ left: this.px(64) })
            }
            .width('100%')
          }, (mail: SmMail) => `${mail.sender}`)
        }
        .width('100%')
        .backgroundColor(SM_CARD)
        .borderRadius(this.px(7))
        .margin({ left: this.px(12), right: this.px(12), top: this.px(12) })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .align(Alignment.Top)

      Text('邮件为界面示例；本镜像未配置邮件账户，不会真实收发。版式取自 EmailSmartisan.apk 的白底列表与蓝色未读点。')
        .fontSize(this.px(9))
        .fontColor(SM_CHEV)
        .fontFamily(TNT_FONT_FAMILY)
        .lineHeight(this.px(13))
        .width('100%')
        .padding({ left: this.px(16), right: this.px(16), top: this.px(12), bottom: this.px(12) })
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  private smMailDetail() {
    Column() {
      Column({ space: this.px(6) }) {
        Text(this.smMails()[this.mailSel].subject)
          .fontSize(this.px(16))
          .fontWeight(FontWeight.Medium)
          .fontColor('#222222')
          .fontFamily(TNT_FONT_FAMILY)
        Row({ space: this.px(8) }) {
          Text(this.smMails()[this.mailSel].sender)
            .fontSize(this.px(11))
            .fontColor('#666666')
            .fontFamily(TNT_FONT_FAMILY)
          Text(this.smMails()[this.mailSel].time)
            .fontSize(this.px(10))
            .fontColor('#999999')
            .fontFamily(TNT_FONT_FAMILY)
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding({ left: this.px(18), right: this.px(18), top: this.px(16), bottom: this.px(12) })

      Scroll() {
        Text(this.smMails()[this.mailSel].body)
          .fontSize(this.px(12.5))
          .fontColor('#333333')
          .fontFamily(TNT_FONT_FAMILY)
          .lineHeight(this.px(21))
          .width('100%')
          .padding({ left: this.px(18), right: this.px(18) })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .align(Alignment.Top)

      Row({ space: this.px(10) }) {
        Button('回复')
          .fontSize(this.px(11.5))
          .fontColor('#333333')
          .backgroundColor('#EFEFF0')
          .height(this.px(32))
          .borderRadius(this.px(16))
          .onClick(() => this.notify('示例环境不发送邮件'))
        Button('转发')
          .fontSize(this.px(11.5))
          .fontColor('#333333')
          .backgroundColor('#EFEFF0')
          .height(this.px(32))
          .borderRadius(this.px(16))
          .onClick(() => this.notify('示例环境不发送邮件'))
        Blank()
        Button('删除')
          .fontSize(this.px(11.5))
          .fontColor('#D44D44')
          .backgroundColor('#FFF1F0')
          .height(this.px(32))
          .borderRadius(this.px(16))
          .onClick(() => {
            this.mailSel = -1;
            this.notify('示例邮件不会真正删除');
          })
      }
      .width('100%')
      .padding({ left: this.px(14), right: this.px(14), top: this.px(8), bottom: this.px(10) })
      .border({ width: { top: 1 }, color: SM_LINE })
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  private smBrowserPage() {
    Column() {
      Row({ space: this.px(8) }) {
        Text('‹')
          .fontSize(this.px(20))
          .fontColor('#B3B3B3')
          .fontFamily(TNT_FONT_FAMILY)
          .width(this.px(24))
          .height(this.px(32))
          .textAlign(TextAlign.Center)
          .onClick(() => this.notify('没有上一页'))
        Text('›')
          .fontSize(this.px(20))
          .fontColor('#B3B3B3')
          .fontFamily(TNT_FONT_FAMILY)
          .width(this.px(24))
          .height(this.px(32))
          .textAlign(TextAlign.Center)
          .onClick(() => this.notify('没有下一页'))
        Row({ space: this.px(6) }) {
          Text('smartisan.com')
            .fontSize(this.px(11))
            .fontColor('#666666')
            .fontFamily(TNT_FONT_FAMILY)
            .layoutWeight(1)
            .maxLines(1)
          Text('⟳')
            .fontSize(this.px(14))
            .fontColor('#999999')
            .fontFamily(TNT_FONT_FAMILY)
            .onClick(() => this.notify('示例环境不加载网页'))
        }
        .layoutWeight(1)
        .height(this.px(32))
        .padding({ left: this.px(12), right: this.px(10) })
        .backgroundColor('#EFEFF0')
        .borderRadius(this.px(16))
      }
      .width('100%')
      .height(this.px(46))
      .padding({ left: this.px(10), right: this.px(10) })
      .backgroundColor('#FFFFFF')

      Column() {
        Image($rawfile('smartisan-mark.png'))
          .width(this.px(64))
          .height(this.px(64))
          .objectFit(ImageFit.Contain)
          .margin({ top: this.px(34) })
        Text('Smartisan 浏览器')
          .fontSize(this.px(13))
          .fontColor('#666666')
          .fontFamily(TNT_FONT_FAMILY)
          .margin({ top: this.px(8) })

        Row() {
          TextInput({ placeholder: '搜索或输入网址', text: this.brQuery })
            .fontSize(this.px(12))
            .fontColor(SM_INK)
            .placeholderColor('#B3B3B3')
            .placeholderFont({ size: this.px(12) })
            .fontFamily(TNT_FONT_FAMILY)
            .backgroundColor(Color.Transparent)
            .height(this.px(40))
            .layoutWeight(1)
            .onChange((value: string) => { this.brQuery = value; })
            .onSubmit(() => this.notify('示例环境未接入网络'))
          Text('搜索')
            .fontSize(this.px(11))
            .fontColor(SM_ACCENT)
            .fontFamily(TNT_FONT_FAMILY)
            .padding({ left: this.px(8), right: this.px(14) })
            .onClick(() => this.notify('示例环境未接入网络'))
        }
        .width('100%')
        .height(this.px(40))
        .backgroundColor('#FFFFFF')
        .borderRadius(this.px(20))
        .margin({ left: this.px(36), right: this.px(36), top: this.px(18) })
        .shadow({ radius: 8, color: '#14000000', offsetX: 0, offsetY: 2 })

        Grid() {
          ForEach([
            ['锤', '锤子科技', '#D03A34'], ['京', '京东', '#E65C53'], ['微', '微博', '#D44D44'],
            ['知', '知乎', '#4A7BD9'], ['豆', '豆瓣', '#5BA36E'], ['哔', '哔哩哔哩', '#7BA7D9']
          ], (tile: string[]) => {
            GridItem() {
              Column({ space: this.px(6) }) {
                Stack({ alignContent: Alignment.Center }) {
                  Column()
                    .width(this.px(52))
                    .height(this.px(52))
                    .borderRadius(this.px(10))
                    .backgroundColor(tile[2])
                  Text(tile[0])
                    .fontSize(this.px(22))
                    .fontColor('#FFFFFF')
                    .fontFamily(TNT_FONT_FAMILY)
                }
                .width(this.px(52))
                .height(this.px(52))
                Text(tile[1])
                  .fontSize(this.px(10))
                  .fontColor('#666666')
                  .fontFamily(TNT_FONT_FAMILY)
                  .maxLines(1)
              }
              .width('100%')
              .padding({ top: this.px(10), bottom: this.px(10) })
              .onClick(() => this.notify('示例环境未接入网络'))
            }
          }, (tile: string[]) => `${tile[1]}`)
        }
        .columnsTemplate('1fr 1fr 1fr')
        .columnsGap(this.px(8))
        .rowsGap(this.px(4))
        .width('100%')
        .padding({ left: this.px(44), right: this.px(44), top: this.px(28) })

        Blank()
      }
      .width('100%')
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Center)

      Text('浏览器为界面示例；本镜像未接入 Chromium 内核，搜索与快捷方式不会加载网页。版式取自 BrowserChrome.apk 的锤子浏览器起始页。')
        .fontSize(this.px(9))
        .fontColor(SM_CHEV)
        .fontFamily(TNT_FONT_FAMILY)
        .lineHeight(this.px(13))
        .width('100%')
        .padding({ left: this.px(16), right: this.px(16), bottom: this.px(12) })
    }
    .width('100%')
    .layoutWeight(1)
    .backgroundColor('#FAFAFA')
  }

  private smVideos(): SmVideo[] {
    return [
      { title: '桌面壁纸 · 山脊', poster: 'wp-05.jpg', duration: '02:40' },
      { title: '桌面壁纸 · 海岸', poster: 'wp-12.jpg', duration: '01:28' },
      { title: '桌面壁纸 · 城市', poster: 'wp-22.jpg', duration: '03:05' }
    ];
  }

  @Builder
  private smVideoPage() {
    Column() {
      Row() {
        Text('视频')
          .fontSize(this.px(14))
          .fontColor('#E6FFFFFF')
          .fontFamily(TNT_FONT_FAMILY)
        Blank()
        Text('×')
          .fontSize(this.px(22))
          .fontColor('#B3FFFFFF')
          .fontFamily(TNT_FONT_FAMILY)
          .width(this.px(40))
          .height(this.px(40))
          .textAlign(TextAlign.Center)
          .onClick(() => this.closeSmartisan())
      }
      .width('100%')
      .height(this.px(42))
      .padding({ left: this.px(16), right: this.px(6) })

      Stack({ alignContent: Alignment.Center }) {
        Image($rawfile(this.smVideos()[this.vidSel].poster))
          .width('100%')
          .aspectRatio(16 / 9)
          .objectFit(ImageFit.Cover)
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor('#33000000')
        Stack({ alignContent: Alignment.Center }) {
          Column()
            .width(this.px(62))
            .height(this.px(62))
            .borderRadius(this.px(31))
            .backgroundColor('#66000000')
            .border({ width: 1, color: '#66FFFFFF' })
          Text(this.vidPlaying ? '❚❚' : '▶')
            .fontSize(this.px(22))
            .fontColor('#FFFFFF')
            .fontFamily(TNT_FONT_FAMILY)
        }
        .width(this.px(62))
        .height(this.px(62))
        .onClick(() => { this.vidPlaying = !this.vidPlaying; })

        Column() {
          Blank()
          Column({ space: this.px(6) }) {
            Stack({ alignContent: Alignment.Start }) {
              Column().width('100%').height(this.px(2)).backgroundColor('#4DFFFFFF')
              Column().width(`${this.vidProgress}%`).height(this.px(2)).backgroundColor('#E6FFFFFF')
            }
            .width('100%')
            .height(this.px(2))
            Row() {
              Text('00:12')
                .fontSize(this.px(9))
                .fontColor('#B3FFFFFF')
                .fontFamily(TNT_FONT_FAMILY)
              Blank()
              Text(this.smVideos()[this.vidSel].duration)
                .fontSize(this.px(9))
                .fontColor('#B3FFFFFF')
                .fontFamily(TNT_FONT_FAMILY)
            }
            .width('100%')
          }
          .width('100%')
          .padding({ left: this.px(12), right: this.px(12), bottom: this.px(10) })
          .linearGradient({ angle: 180, colors: [['#00000000', 0.0], ['#99000000', 1.0]] })
        }
        .width('100%')
        .height('100%')
      }
      .width('100%')
      .aspectRatio(16 / 9)
      .backgroundColor('#000000')

      Row() {
        Column({ space: this.px(2) }) {
          Text(this.smVideos()[this.vidSel].title)
            .fontSize(this.px(13))
            .fontColor('#E6FFFFFF')
            .fontFamily(TNT_FONT_FAMILY)
          Text('示例片段 · 未接入视频解码')
            .fontSize(this.px(9))
            .fontColor('#80FFFFFF')
            .fontFamily(TNT_FONT_FAMILY)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        Text('全屏')
          .fontSize(this.px(11))
          .fontColor('#80FFFFFF')
          .fontFamily(TNT_FONT_FAMILY)
          .onClick(() => this.notify('全屏播放尚未接入'))
      }
      .width('100%')
      .padding({ left: this.px(14), right: this.px(14), top: this.px(10), bottom: this.px(4) })

      Scroll() {
        Column() {
          ForEach(this.smVideos(), (video: SmVideo, index: number) => {
            Row({ space: this.px(10) }) {
              Stack() {
                Image($rawfile(video.poster))
                  .width(this.px(96))
                  .height(this.px(54))
                  .objectFit(ImageFit.Cover)
                Text('▶')
                  .fontSize(this.px(12))
                  .fontColor('#E6FFFFFF')
                  .fontFamily(TNT_FONT_FAMILY)
              }
              .width(this.px(96))
              .height(this.px(54))
              .borderRadius(this.px(3))
              .clip(true)

              Column({ space: this.px(3) }) {
                Text(video.title)
                  .fontSize(this.px(11.5))
                  .fontColor(this.vidSel === index ? '#FFFFFF' : '#CCFFFFFF')
                  .fontFamily(TNT_FONT_FAMILY)
                  .maxLines(1)
                Text('桌面壁纸合集')
                  .fontSize(this.px(9))
                  .fontColor('#66FFFFFF')
                  .fontFamily(TNT_FONT_FAMILY)
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)
            }
            .width('100%')
            .height(this.px(70))
            .padding({ left: this.px(14), right: this.px(14) })
            .onClick(() => {
              this.vidSel = index;
              this.vidProgress = 0;
              this.vidPlaying = false;
            })
          }, (video: SmVideo) => video.title)
        }
        .width('100%')
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .align(Alignment.Top)

      Text('视频封面取自系统内置壁纸；本镜像未包含视频文件与解码器，播放进度仅演示界面状态。')
        .fontSize(this.px(9))
        .fontColor('#66FFFFFF')
        .fontFamily(TNT_FONT_FAMILY)
        .lineHeight(this.px(13))
        .width('100%')
        .padding({ left: this.px(14), right: this.px(14), bottom: this.px(10) })
    }
    .width('100%')
    .layoutWeight(1)
    .backgroundColor('#0D0D0D')
  }

  @Builder
  private smCameraPage() {
    Stack() {
      Column() {
        Row() {
          Text('×')
            .fontSize(this.px(22))
            .fontColor('#E6FFFFFF')
            .fontFamily(TNT_FONT_FAMILY)
            .width(this.px(40))
            .height(this.px(40))
            .textAlign(TextAlign.Center)
            .onClick(() => this.closeSmartisan())
          Blank()
          Text(this.camFlash ? '闪光灯 开' : '闪光灯')
            .fontSize(this.px(10.5))
            .fontColor(this.camFlash ? '#F2C15A' : '#B3FFFFFF')
            .fontFamily(TNT_FONT_FAMILY)
            .padding({ left: this.px(8), right: this.px(8) })
            .onClick(() => { this.camFlash = !this.camFlash; })
          Text('HDR')
            .fontSize(this.px(10.5))
            .fontColor('#F2C15A')
            .fontFamily(TNT_FONT_FAMILY)
            .padding({ left: this.px(8), right: this.px(8) })
          Text('设置')
            .fontSize(this.px(10.5))
            .fontColor('#B3FFFFFF')
            .fontFamily(TNT_FONT_FAMILY)
            .padding({ left: this.px(8), right: this.px(12) })
            .onClick(() => this.notify('相机设置尚未接入'))
        }
        .width('100%')
        .height(this.px(46))

        Stack({ alignContent: Alignment.Center }) {
          Stack() {
            Row() {
              Blank()
              Column().width(1).height('100%').backgroundColor('#1FFFFFFF')
              Blank()
              Column().width(1).height('100%').backgroundColor('#1FFFFFFF')
              Blank()
            }
            .width('100%')
            .height('100%')
            Column() {
              Blank()
              Row().width('100%').height(1).backgroundColor('#1FFFFFFF')
              Blank()
              Row().width('100%').height(1).backgroundColor('#1FFFFFFF')
              Blank()
            }
            .width('100%')
            .height('100%')
          }
          .width('100%')
          .height('100%')

          Column({ space: this.px(6) }) {
            Text('未检测到摄像头')
              .fontSize(this.px(13))
              .fontColor('#80FFFFFF')
              .fontFamily(TNT_FONT_FAMILY)
            Text('模拟取景框 · 快门仅演示')
              .fontSize(this.px(9.5))
              .fontColor('#4DFFFFFF')
              .fontFamily(TNT_FONT_FAMILY)
          }
          .alignItems(HorizontalAlign.Center)
        }
        .layoutWeight(1)
        .width('100%')
        .backgroundColor('#000000')

        Row({ space: this.px(40) }) {
          Text('拍照')
            .fontSize(this.px(12))
            .fontColor(this.camMode === '拍照' ? '#F2C15A' : '#80FFFFFF')
            .fontFamily(TNT_FONT_FAMILY)
            .onClick(() => { this.camMode = '拍照'; })
          Text('录像')
            .fontSize(this.px(12))
            .fontColor(this.camMode === '录像' ? '#F2C15A' : '#80FFFFFF')
            .fontFamily(TNT_FONT_FAMILY)
            .onClick(() => { this.camMode = '录像'; })
          Text('专业')
            .fontSize(this.px(12))
            .fontColor(this.camMode === '专业' ? '#F2C15A' : '#80FFFFFF')
            .fontFamily(TNT_FONT_FAMILY)
            .onClick(() => { this.camMode = '专业'; })
        }
        .width('100%')
        .height(this.px(46))
        .justifyContent(FlexAlign.Center)

        Row() {
          Column()
            .width(this.px(44))
            .height(this.px(44))
            .borderRadius(this.px(5))
            .backgroundColor('#1FFFFFFF')
            .border({ width: 1, color: '#33FFFFFF' })
          Blank()
          Stack({ alignContent: Alignment.Center }) {
            Column()
              .width(this.px(70))
              .height(this.px(70))
              .borderRadius(this.px(35))
              .backgroundColor('#E6FFFFFF')
            Column()
              .width(this.px(58))
              .height(this.px(58))
              .borderRadius(this.px(29))
              .backgroundColor('#FFFFFF')
          }
          .width(this.px(70))
          .height(this.px(70))
          .onClick(() => {
            this.camPressed = true;
            setTimeout(() => {
              this.camPressed = false;
              this.notify('已模拟快门：当前设备未检测到摄像头');
            }, 170);
          })
          Blank()
          Text('↺')
            .fontSize(this.px(22))
            .fontColor('#B3FFFFFF')
            .fontFamily(TNT_FONT_FAMILY)
            .width(this.px(44))
            .height(this.px(44))
            .textAlign(TextAlign.Center)
            .onClick(() => this.notify('前后摄像头切换尚未接入'))
        }
        .width('100%')
        .height(this.px(110))
        .padding({ left: this.px(26), right: this.px(26), bottom: this.px(16) })
        .alignItems(VerticalAlign.Center)

        Text('相机界面取自 CameraSmartisan.apk 的深色取景框与白色快门；QEMU 未暴露摄像头设备，故只展示取景框。')
          .fontSize(this.px(8.5))
          .fontColor('#4DFFFFFF')
          .fontFamily(TNT_FONT_FAMILY)
          .lineHeight(this.px(12))
          .width('100%')
          .textAlign(TextAlign.Center)
          .padding({ left: this.px(20), right: this.px(20), bottom: this.px(8) })
      }
      .width('100%')
      .height('100%')

      if (this.camPressed) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor('#E6FFFFFF')
      }
    }
    .width('100%')
    .layoutWeight(1)
    .backgroundColor('#000000')
  }

  @Builder
  private sysWindow() {
    Column() {
      Row({ space: this.px(8) }) {
        Stack() {
          Column()
            .width(this.px(22))
            .height(this.px(22))
            .borderRadius(this.px(5))
            .backgroundColor(WIN_ACCENT)
          this.sysGlyph(this.sysTab, '#FFFFFF', 14)
        }
        .width(this.px(22))
        .height(this.px(22))

        Text(this.sysToolTitle())
          .fontSize(this.px(12))
          .fontWeight(FontWeight.Medium)
          .fontColor(WIN_INK)
          .fontFamily(TNT_FONT_FAMILY)
        Blank()
        this.sysWinButton('min')
        this.sysWinButton('max')
        this.sysWinButton('close')
      }
      .width('100%')
      .height(this.px(40))
      .padding({ left: this.px(14) })
      .backgroundColor(WIN_TITLE)
      .border({ width: { bottom: 1 }, color: WIN_LINE })
      .gesture(PanGesture({ fingers: 1, direction: PanDirection.All, distance: 4 })
        .onActionStart(() => {
          this.sysDragX0 = this.sysWinX;
          this.sysDragY0 = this.sysWinY;
          this.sysDragging = true;
        })
        .onActionUpdate((event: GestureEvent) => {
          this.sysWinX = this.winClampX(this.sysDragX0 + event.offsetX);
          this.sysWinY = this.winClampY(this.sysDragY0 + event.offsetY);
        })
        .onActionEnd(() => {
          this.sysDragging = false;
        })
        .onActionCancel(() => {
          this.sysDragging = false;
        }))

      if (this.sysTab === 'task') {
        Row({ space: this.px(2) }) {
          this.sysTaskTabChip('进程', 'process')
          this.sysTaskTabChip('性能', 'performance')
        }
        .width('100%')
        .height(this.px(40))
        .padding({ left: this.px(10) })
        .backgroundColor(WIN_SURFACE)
        .border({ width: { bottom: 1 }, color: WIN_LINE })
      }

      if (this.sysTab === 'task') {
        if (this.sysTaskTab === 'process') {
          this.taskProcessView()
        } else {
          this.taskPerformanceView()
        }
      } else if (this.sysTab === 'disk') {
        this.diskToolView()
      } else {
        this.deviceManagerView()
      }

      Row() {
        Text(this.sysTab === 'task'
          ? this.procSummary()
          : (this.sysTab === 'disk' ? `${this.sysDisks.length} 个卷 · 实时数据` : `${this.sysDevices.length} 个设备 · /proc 实时数据`))
          .fontSize(this.px(10.5))
          .fontColor(WIN_MUTED)
          .fontFamily(TNT_FONT_FAMILY)
        Blank()
        if (this.sysTab === 'task') {
          Button('刷新')
            .fontSize(this.px(11))
            .fontColor(WIN_INK)
            .height(this.px(26))
            .backgroundColor('#FFFFFF')
            .borderRadius(this.px(4))
            .border({ width: 1, color: WIN_LINE })
            .onClick(() => {
              this.sampleCpu();
              this.sampleMem();
              this.sampleProcesses();
            })
        } else {
          Button('刷新')
            .fontSize(this.px(11))
            .fontColor(WIN_INK)
            .height(this.px(26))
            .backgroundColor('#FFFFFF')
            .borderRadius(this.px(4))
            .border({ width: 1, color: WIN_LINE })
            .onClick(() => {
              if (this.sysTab === 'disk') {
                this.refreshDisks();
              } else {
                this.refreshDevices();
              }
            })
        }
        if (this.sysTab === 'task') {
          Button('结束任务')
            .fontSize(this.px(11))
            .fontColor(WIN_INK)
            .height(this.px(26))
            .margin({ left: this.px(8) })
            .backgroundColor('#FFFFFF')
            .borderRadius(this.px(4))
            .border({ width: 1, color: WIN_LINE })
            .enabled(this.selectedProc() !== undefined && this.selectedProc()?.system !== true)
            .opacity(this.selectedProc() !== undefined && this.selectedProc()?.system !== true ? 1 : 0.45)
            .onClick(() => {
              const item = this.selectedProc();
              if (item !== undefined) {
                this.endSysProcess(item);
              }
            })
        }
      }
      .width('100%')
      .height(this.px(44))
      .padding({ left: this.px(14), right: this.px(14) })
      .backgroundColor(WIN_TITLE)
      .border({ width: { top: 1 }, color: WIN_LINE })
    }
    .width(this.sysMax ? '96%' : (this.compact() ? '94%' : this.px(980)))
    .height(this.sysMax ? '94%' : (this.compact() ? '88%' : this.px(640)))
    .backgroundColor(WIN_SURFACE)
    .borderRadius(this.px(10))
    .border({ width: 1, color: '#5A647366' })
    .shadow({
      radius: this.px(36 + this.winLift(this.sysDragging, this.sysHover)),
      color: this.sysDragging ? '#8A000000' : '#70000000',
      offsetX: 0,
      offsetY: this.px(this.sysDragging ? 28 : 20)
    })
    .scale({ x: this.sysDragging ? 1.004 : 1, y: this.sysDragging ? 1.004 : 1 })
    .animation({ duration: 160, curve: Curve.EaseOut })
    .onHover((isHover: boolean) => {
      this.sysHover = isHover;
    })
    .clip(true)
  }

  @Builder
  private sysWinButton(kind: string) {
    Stack() {
      if (kind === 'min') {
        Path()
          .commands('M5 12 H15')
          .stroke(WIN_INK)
          .strokeWidth(1.2)
          .fill(Color.Transparent)
      } else if (kind === 'max') {
        Path()
          .commands('M5.6 5.6 H14.4 V14.4 H5.6 Z')
          .stroke(WIN_INK)
          .strokeWidth(1.2)
          .fill(Color.Transparent)
      } else {
        Path()
          .commands('M6 6 L14 14 M14 6 L6 14')
          .stroke(WIN_INK)
          .strokeWidth(1.3)
          .strokeLineCap(LineCapStyle.Round)
          .fill(Color.Transparent)
      }
    }
    .width(this.px(46))
    .height(this.px(40))
    .alignContent(Alignment.Center)
    .onClick(() => {
      if (kind === 'max') {
        this.sysMax = !this.sysMax;
      } else {
        this.closeSysTools();
      }
    })
  }

  @Builder
  private sysTaskTabChip(label: string, key: 'process' | 'performance') {
    Column() {
      Text(label)
        .fontSize(this.px(12))
        .fontColor(this.sysTaskTab === key ? WIN_INK : WIN_MUTED)
        .fontWeight(this.sysTaskTab === key ? FontWeight.Medium : FontWeight.Normal)
        .fontFamily(TNT_FONT_FAMILY)
      Column()
        .width(this.px(40))
        .height(this.px(2))
        .borderRadius(this.px(1))
        .backgroundColor(this.sysTaskTab === key ? WIN_ACCENT : '#00000000')
        .margin({ top: this.px(9) })
    }
    .height(this.px(39))
    .justifyContent(FlexAlign.End)
    .padding({ left: this.px(14), right: this.px(14) })
    .onClick(() => { this.sysTaskTab = key; })
  }

  @Builder
  private taskProcessView() {
    Column() {
      Row() {
        Text('名称')
          .fontSize(this.px(10.5))
          .fontColor(WIN_MUTED)
          .layoutWeight(1)
        Text('标识')
          .fontSize(this.px(10.5))
          .fontColor(WIN_MUTED)
          .width(this.px(80))
        Text('状态')
          .fontSize(this.px(10.5))
          .fontColor(WIN_MUTED)
          .width(this.px(80))
        Text('CPU')
          .fontSize(this.px(10.5))
          .fontColor(WIN_MUTED)
          .width(this.px(70))
        Text('内存')
          .fontSize(this.px(10.5))
          .fontColor(WIN_MUTED)
          .width(this.px(96))
      }
      .width('100%')
      .height(this.px(30))
      .padding({ left: this.px(14), right: this.px(14) })
      .backgroundColor('#E7ECF3')
      .border({ width: { bottom: 1 }, color: WIN_LINE })

      if (this.sysProcs.length === 0) {
        Column({ space: this.px(6) }) {
          Text(this.sysStatus.length > 0 ? this.sysStatus : '正在读取进程…')
            .fontSize(this.px(12))
            .fontColor(WIN_MUTED)
          if (this.sysRestricted) {
            Text('系统沙箱限制：仅能显示可访问的应用任务')
              .fontSize(this.px(10))
              .fontColor('#8A93A0')
          }
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        Scroll() {
          Column() {
            ForEach(this.sysProcs, (item: SysProcess, index: number) => {
              Row() {
                Row({ space: this.px(7) }) {
                  Circle()
                    .width(this.px(7))
                    .height(this.px(7))
                    .fill(item.system ? '#9AA3AF' : WIN_ACCENT)
                  Text(item.name)
                    .fontSize(this.px(11.5))
                    .fontColor(WIN_INK)
                    .fontFamily(TNT_FONT_FAMILY)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .layoutWeight(1)
                Text(this.procIdText(item))
                  .fontSize(this.px(11))
                  .fontColor(WIN_MUTED)
                  .width(this.px(80))
                Text(item.state)
                  .fontSize(this.px(11))
                  .fontColor(WIN_MUTED)
                  .width(this.px(80))
                Text(item.cpu >= 0 ? `${item.cpu}%` : '—')
                  .fontSize(this.px(11))
                  .fontColor(item.cpu >= 20 ? '#B3261E' : WIN_INK)
                  .width(this.px(70))
                Text(item.memKb >= 0 ? `${(item.memKb / 1024).toFixed(1)} MB` : '—')
                  .fontSize(this.px(11))
                  .fontColor(WIN_INK)
                  .width(this.px(96))
              }
              .width('100%')
              .height(this.px(31))
              .padding({ left: this.px(14), right: this.px(14) })
              .backgroundColor(this.sysSelectedPid === item.pid ? '#D8E9FB' :
                (index % 2 === 0 ? '#FFFFFF' : '#F7F9FC'))
              .border({ width: { bottom: 1 }, color: '#EDF0F4' })
              .onClick(() => { this.sysSelectedPid = item.pid; })
            }, (item: SysProcess) => `${item.pid}_${item.cpu}_${item.memKb}_${item.state}`)
          }
          .width('100%')
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Auto)
        .align(Alignment.TopStart)
      }
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  private taskPerformanceView() {
    Scroll() {
      Column({ space: this.px(10) }) {
        Row({ space: this.px(10) }) {
          Column() {
            Row() {
              Text('CPU')
                .fontSize(this.px(11))
                .fontColor(WIN_MUTED)
              Blank()
              Text(this.sysCpuKnown ? `${this.sysCpu}%` : '—')
                .fontSize(this.px(22))
                .fontWeight(FontWeight.Lighter)
                .fontColor(WIN_INK)
            }
            .width('100%')
            Stack({ alignContent: Alignment.Bottom }) {
              Row({ space: this.px(2) }) {
                ForEach(this.sysCpuHistory, (value: number) => {
                  Column()
                    .width(this.px(6))
                    .height(`${Math.max(3, value)}%`)
                    .backgroundColor(WIN_ACCENT)
                    .opacity(0.75)
                    .borderRadius(this.px(1))
                })
              }
              .width('100%')
              .height('100%')
              .justifyContent(FlexAlign.End)
              .alignItems(VerticalAlign.Bottom)
            }
            .width('100%')
            .height(this.px(74))
            .margin({ top: this.px(8) })
            if (!this.sysCpuKnown) {
              Text('系统沙箱限制，CPU 实时统计不可用')
                .fontSize(this.px(9.5))
                .fontColor(WIN_MUTED)
                .margin({ top: this.px(6) })
            }
          }
          .layoutWeight(1)
          .padding(this.px(12))
          .backgroundColor('#FFFFFF')
          .borderRadius(this.px(6))
          .border({ width: 1, color: WIN_LINE })

          Column() {
            Row() {
              Text('内存')
                .fontSize(this.px(11))
                .fontColor(WIN_MUTED)
              Blank()
              Text(this.sysMemTotalKb > 0 ? `${Math.round(this.sysMemUsedKb / this.sysMemTotalKb * 100)}%` : '—')
                .fontSize(this.px(22))
                .fontWeight(FontWeight.Lighter)
                .fontColor(WIN_INK)
            }
            .width('100%')
            Text(this.sysMemTotalKb > 0
              ? `${this.fmtKb(this.sysMemUsedKb)} / ${this.fmtKb(this.sysMemTotalKb)}`
              : '系统沙箱限制，内存统计不可用')
              .fontSize(this.px(10.5))
              .fontColor(WIN_MUTED)
              .margin({ top: this.px(6) })
            Stack() {
              Column()
                .width('100%')
                .height(this.px(8))
                .borderRadius(this.px(4))
                .backgroundColor('#E2E7EF')
              Row()
                .width(`${this.sysMemTotalKb > 0 ? Math.min(100, Math.round(this.sysMemUsedKb / this.sysMemTotalKb * 100)) : 0}%`)
                .height(this.px(8))
                .borderRadius(this.px(4))
                .backgroundColor(WIN_ACCENT)
            }
            .width('100%')
            .margin({ top: this.px(10) })
          }
          .layoutWeight(1)
          .padding(this.px(12))
          .backgroundColor('#FFFFFF')
          .borderRadius(this.px(6))
          .border({ width: 1, color: WIN_LINE })
        }
        .width('100%')

        Column() {
          this.sysInfoRow('设备', this.sysParam('const.product.model').length > 0 ?
            this.sysParam('const.product.model') : 'Revolution III')
          this.sysInfoRow('系统', this.sysVersionText())
          this.sysInfoRow('分辨率', `${Math.round(this.screenWidth)} × ${Math.round(this.screenHeight)}`)
          this.sysInfoRow('运行时间', this.sysUptime.length > 0 ? this.sysUptime : '—')
          this.sysInfoRow('进程数', `${this.procCount()}`)
          this.sysInfoRow('应用任务', `${this.sysProcs.length - this.procCount()}`)
        }
        .width('100%')
        .padding(this.px(12))
        .backgroundColor('#FFFFFF')
        .borderRadius(this.px(6))
        .border({ width: 1, color: WIN_LINE })
      }
      .width('100%')
      .padding(this.px(12))
    }
    .width('100%')
    .layoutWeight(1)
    .scrollBar(BarState.Auto)
    .align(Alignment.TopStart)
  }

  @Builder
  private sysInfoRow(label: string, value: string) {
    Row() {
      Text(label)
        .fontSize(this.px(11))
        .fontColor(WIN_MUTED)
        .width(this.px(90))
      Text(value)
        .fontSize(this.px(11))
        .fontColor(WIN_INK)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
    }
    .width('100%')
    .height(this.px(28))
  }

  @Builder
  private diskToolView() {
    Scroll() {
      Column({ space: this.px(10) }) {
        Row() {
          Text('卷')
            .fontSize(this.px(11))
            .fontColor(WIN_MUTED)
          Blank()
          Text('磁盘工具显示本机卷容量与使用情况')
            .fontSize(this.px(10))
            .fontColor(WIN_FAINT)
        }
        .width('100%')

        Row({ space: this.px(10) }) {
          Button('AI 清理')
            .height(this.px(30))
            .fontSize(this.px(12))
            .fontColor('#FFFFFF')
            .backgroundColor(this.aiCleanBusy ? '#8A97A8' : '#1E5BB8')
            .borderRadius(this.px(6))
            .padding({ left: this.px(16), right: this.px(16) })
            .enabled(!this.aiCleanBusy)
            .onClick(() => this.startAiDiskClean())
          if (this.aiCleanBusy) {
            Text(this.aiCleanStage)
              .fontSize(this.px(10.5))
              .fontColor(WIN_MUTED)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
          } else if (this.aiCleanPaths.length > 0) {
            Button(`一键释放 ${this.fmSize(this.aiCleanBytes)}`)
              .height(this.px(30))
              .fontSize(this.px(12))
              .fontColor('#FFFFFF')
              .backgroundColor('#2E7D32')
              .borderRadius(this.px(6))
              .padding({ left: this.px(16), right: this.px(16) })
              .onClick(() => this.runAiDiskClean())
            Blank()
          } else {
            Blank()
          }
        }
        .width('100%')

        if (this.aiCleanReport.length > 0) {
          Text(this.aiCleanReport)
            .fontSize(this.px(10.5))
            .fontColor(WIN_MUTED)
            .width('100%')
            .padding(this.px(10))
            .backgroundColor('#F2F6FB')
            .borderRadius(this.px(6))
        }

        if (this.sysDisks.length === 0) {
          Text(this.sysStatus.length > 0 ? this.sysStatus : '正在读取…')
            .fontSize(this.px(12))
            .fontColor(WIN_MUTED)
            .margin({ top: this.px(20) })
        } else {
          ForEach(this.sysDisks, (disk: SysDisk) => {
            Row({ space: this.px(12) }) {
              Stack() {
                Column()
                  .width(this.px(36))
                  .height(this.px(36))
                  .borderRadius(this.px(8))
                  .backgroundColor('#1E5BB8')
                this.sysGlyph('disk', '#FFFFFF', 20)
              }
              .width(this.px(36))
              .height(this.px(36))

              Column({ space: this.px(6) }) {
                Row() {
                  Text(disk.label)
                    .fontSize(this.px(12))
                    .fontWeight(FontWeight.Medium)
                    .fontColor(WIN_INK)
                  Text(disk.mount)
                    .fontSize(this.px(10))
                    .fontColor(WIN_FAINT)
                    .margin({ left: this.px(8) })
                  Blank()
                  Text(`${this.diskUsedPercent(disk)}%`)
                    .fontSize(this.px(11))
                    .fontColor(WIN_INK)
                }
                .width('100%')
                Stack() {
                  Column()
                    .width('100%')
                    .height(this.px(8))
                    .borderRadius(this.px(4))
                    .backgroundColor('#E2E7EF')
                  Row()
                    .width(`${this.diskUsedPercent(disk)}%`)
                    .height(this.px(8))
                    .borderRadius(this.px(4))
                    .backgroundColor(this.diskUsedPercent(disk) >= 90 ? '#C42B1C' : WIN_ACCENT)
                }
                .width('100%')
                Row() {
                  Text(`${this.fmtBytes(disk.total - disk.free)} 已用 · ${this.fmtBytes(disk.free)} 可用`)
                    .fontSize(this.px(10))
                    .fontColor(WIN_MUTED)
                  Blank()
                  Text(`共 ${this.fmtBytes(disk.total)}`)
                    .fontSize(this.px(10))
                    .fontColor(WIN_MUTED)
                }
                .width('100%')
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)
            }
            .width('100%')
            .padding(this.px(12))
            .backgroundColor('#FFFFFF')
            .borderRadius(this.px(6))
            .border({ width: 1, color: WIN_LINE })
          }, (disk: SysDisk) => `${disk.label}:${disk.total}:${disk.free}`)
        }
      }
      .width('100%')
      .padding(this.px(12))
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .layoutWeight(1)
    .scrollBar(BarState.Auto)
    .align(Alignment.TopStart)
  }

  @Builder
  private deviceManagerView() {
    Scroll() {
      Column() {
        Row() {
          Text('设备')
            .fontSize(this.px(11))
            .fontColor(WIN_MUTED)
          Blank()
          Text('按类别分组，数据来自 /proc 与 sysfs')
            .fontSize(this.px(10))
            .fontColor(WIN_FAINT)
        }
        .width('100%')
        .padding({ left: this.px(12), right: this.px(12), top: this.px(10), bottom: this.px(6) })

        if (this.netAssistantOpen) {
          Row({ space: this.px(10) }) {
            Circle()
              .width(this.px(9))
              .height(this.px(9))
              .fill(this.netAssistantChecked ? '#E53935' : '#F9A825')
              .shadow({ radius: this.px(6), color: this.netAssistantChecked ? '#66E53935' : '#66F9A825' })
            Column({ space: this.px(2) }) {
              Text('AI 助手')
                .fontSize(this.px(11))
                .fontWeight(FontWeight.Medium)
                .fontColor(WIN_INK)
              Text(`检测到网卡 ${this.netFaultIface} 断开，${this.netAssistantStatus}`)
                .fontSize(this.px(10.5))
                .fontColor(WIN_MUTED)
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            Button('知道了')
              .height(this.px(26))
              .fontSize(this.px(11))
              .fontColor(WIN_MUTED)
              .backgroundColor('#00000000')
              .border({ width: 1, color: WIN_LINE })
              .borderRadius(this.px(6))
              .padding({ left: this.px(10), right: this.px(10) })
              .onClick(() => {
                this.netAssistantOpen = false;
              })
          }
          .width('100%')
          .padding(this.px(10))
          .backgroundColor('#FDF3F2')
          .borderRadius(this.px(6))
          .border({ width: 1, color: '#F2C4BE' })
          .margin({ left: this.px(12), right: this.px(12), bottom: this.px(6) })
        }

        ForEach(this.deviceGroups(), (group: string) => {
          Column() {
            Row({ space: this.px(8) }) {
              Text('▾')
                .fontSize(this.px(10))
                .fontColor(WIN_MUTED)
              this.sysGlyph(this.deviceIcon(group), WIN_MUTED, 14)
              Text(group)
                .fontSize(this.px(11.5))
                .fontWeight(FontWeight.Medium)
                .fontColor(WIN_INK)
            }
            .width('100%')
            .height(this.px(30))
            .padding({ left: this.px(14) })
            .backgroundColor('#E7ECF3')
            .border({ width: { bottom: 1 }, color: WIN_LINE })

            ForEach(this.devicesOf(group), (device: SysDevice) => {
              Row({ space: this.px(8) }) {
                Column().width(this.px(6))
                Circle()
                  .width(this.px(7))
                  .height(this.px(7))
                  .fill(device.alert ? '#E53935' : '#00000000')
                this.sysGlyph(this.deviceIcon(group), device.alert ? '#E53935' : WIN_MUTED, 14)
                Text(device.name)
                  .fontSize(this.px(11.5))
                  .fontColor(device.alert ? '#B3261E' : WIN_INK)
                  .maxLines(1)
                  .constraintSize({ maxWidth: '45%' })
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Blank()
                Text(device.detail)
                  .fontSize(this.px(10.5))
                  .fontColor(device.alert ? '#B3261E' : WIN_MUTED)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .width('100%')
              .height(this.px(30))
              .padding({ left: this.px(14), right: this.px(14) })
              .backgroundColor(device.alert ? '#FDF3F2' : '#FFFFFF')
              .border({ width: { bottom: 1 }, color: '#EFF2F6' })
            }, (device: SysDevice) => `${device.group}:${device.name}:${device.detail}:${device.alert}`)
          }
          .width('100%')
        }, (group: string) => group)
      }
      .width('100%')
    }
    .width('100%')
    .layoutWeight(1)
    .scrollBar(BarState.Auto)
    .align(Alignment.TopStart)
  }

  private deviceIcon(group: string): string {
    if (group === '处理器') {
      return 'device';
    }
    if (group === '内存') {
      return 'memory';
    }
    if (group === '显示适配器') {
      return 'display';
    }
    if (group === '存储控制器') {
      return 'disk';
    }
    if (group === '网络适配器') {
      return 'network';
    }
    return group === '计算机' ? 'computer' : 'system';
  }

  @Builder
  dynamicBoardGroup(title: string, hint: string) {
    Row() {
      Text(title)
        .fontSize(11)
        .fontColor(PANEL_MUTED)
        .fontWeight(FontWeight.Medium)
      Blank()
      Text(hint)
        .fontSize(9)
        .fontColor(PANEL_FAINT)
    }
    .width('100%')
    .margin({ top: 12, bottom: 6 })
  }

  @Builder
  dynamicBoardBody() {
    Column() {
      Row() {
        Text('AI 动态分栏')
          .fontSize(12)
          .fontColor(PANEL_INK)
          .fontWeight(FontWeight.Medium)
        Text('临时抽屉 · 随输入自动收起')
          .fontSize(9)
          .fontColor(PANEL_FAINT)
          .margin({ left: 8 })
      }
      .width('100%')

      Scroll() {
        Column() {
          this.dynamicBoardGroup('最近文件', `${this.dynamicFiles().length} 项`)
          if (this.dynamicFiles().length === 0) {
            Text('还没有最近保存的文件')
              .fontSize(11)
              .fontColor(PANEL_FAINT)
              .width('100%')
          } else {
            ForEach(this.dynamicFiles(), (file: DesktopFileEntry) => {
              Row() {
                Text(file.name)
                  .fontSize(12)
                  .fontColor(PANEL_INK)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .layoutWeight(1)
                Text(this.fmSize(file.size))
                  .fontSize(9)
                  .fontColor(PANEL_FAINT)
                  .margin({ left: 8 })
              }
              .width('100%')
              .padding({ left: 11, right: 11, top: 8, bottom: 8 })
              .borderRadius(9)
              .backgroundColor('#0D000000')
              .margin({ bottom: 5 })
              .onClick(() => {
                this.openFileHit({
                  name: file.name, path: file.path || '', kind: file.kind,
                  snippet: '最近保存', size: file.size
                })
              })
            }, (file: DesktopFileEntry) => `df-${file.path}`)
          }

          this.dynamicBoardGroup('闪念胶囊', `${this.dynamicNotes().length} 条未完成`)
          if (this.dynamicNotes().length === 0) {
            Text('胶囊里暂时没有灵感')
              .fontSize(11)
              .fontColor(PANEL_FAINT)
              .width('100%')
          } else {
            ForEach(this.dynamicNotes(), (note: QuickNote) => {
              Row() {
                Text(note.text)
                  .fontSize(11)
                  .fontColor(PANEL_MUTED)
                  .maxLines(2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .layoutWeight(1)
              }
              .width('100%')
              .padding({ left: 11, right: 11, top: 7, bottom: 7 })
              .borderRadius(9)
              .backgroundColor('#0D000000')
              .margin({ bottom: 5 })
              .onClick(() => {
                this.notesOpen = true;
                this.searchOpen = false;
                this.dynamicBoardOpen = false;
              })
            }, (note: QuickNote) => `dn-${note.id}`)
          }

          this.dynamicBoardGroup('常用应用', '按最近使用排序')
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(this.frequentApps(), (app: DesktopApp) => {
              Text(app.name)
                .fontSize(11)
                .fontColor(PANEL_INK)
                .padding({ left: 12, right: 12, top: 7, bottom: 7 })
                .borderRadius(9)
                .backgroundColor('#12FFFFFF')
                .margin({ right: 6, bottom: 6 })
                .onClick(() => {
                  this.searchOpen = false;
                  this.dynamicBoardOpen = false;
                  this.launch(app);
                })
            }, (app: DesktopApp) => `da-${app.key}`)
          }
          .width('100%')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .layoutWeight(1)
      .align(Alignment.TopStart)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  fileHitRow(hit: FileHit) {
    Row() {
      Column() {
        Text(hit.name)
          .fontSize(13)
          .fontColor(PANEL_INK)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(hit.snippet)
          .fontSize(10)
          .fontColor(PANEL_MUTED)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Text(this.fmSize(hit.size))
        .fontSize(9)
        .fontColor(PANEL_FAINT)
        .margin({ left: 8 })
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 7, bottom: 7 })
    .borderRadius(10)
    .backgroundColor('#0D000000')
    .margin({ bottom: 5 })
    .onClick(() => this.openFileHit(hit))
  }

  @Builder
  private searchPanel() {
    Column() {
      Row() {
        Text('全局搜索')
          .fontSize(20)
          .fontColor(PANEL_INK)
          .fontWeight(FontWeight.Medium)
        Blank()
        Text('ESC / HOME')
          .fontSize(10)
          .fontColor(PANEL_FAINT)
      }
      .width('100%')

      Search({ value: this.query, placeholder: '搜索应用，或搜索文件内容' })
        .height(48)
        .backgroundColor('#0A000000')
        .borderRadius(14)
        .fontColor(PANEL_INK)
        .placeholderColor(PANEL_FAINT)
        .margin({ top: 18 })
        .onChange((value: string) => {
          this.query = value;
          this.dynamicBoardOpen = value.trim().length === 0;
        })

      if (this.query.trim().length === 0) {
        if (this.dynamicBoardOpen) {
          this.dynamicBoardBody()
        } else {
          Text('点击搜索框，AI 会为你生成临时抽屉')
            .fontSize(13)
            .fontColor(PANEL_MUTED)
            .margin({ top: 40 })
        }
      } else {
        Text(`${this.filteredApps().length} 个应用 · ${this.searchFileHits().length} 个文件`)
          .fontSize(11)
          .fontColor(PANEL_MUTED)
          .margin({ top: 13, bottom: 8 })

        if (this.searchFileHits().length > 0) {
          Text('文件内容')
            .fontSize(10)
            .fontColor(PANEL_FAINT)
            .width('100%')
            .margin({ bottom: 5 })
          Scroll() {
            Column() {
              ForEach(this.searchFileHits().slice(0, 5), (hit: FileHit) => {
                this.fileHitRow(hit)
              }, (hit: FileHit) => `fh-${hit.path}`)
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }
          .width('100%')
          .constraintSize({ maxHeight: 190 })
          .align(Alignment.TopStart)
          .scrollBar(BarState.Off)
          .margin({ bottom: 8 })
        }

        if (this.filteredApps().length === 0 && this.searchFileHits().length === 0) {
          Text('没有找到匹配的应用或文件')
            .fontSize(14)
            .fontColor(PANEL_MUTED)
            .margin({ top: 55 })
        } else {
          Scroll() {
            Column() {
              ForEach(this.rowIndexes(this.filteredApps().length, this.compact() ? 3 : 5), (row: number) => {
                Row() {
                  ForEach(this.rowSlice(this.filteredApps(), row, this.compact() ? 3 : 5), (item: DesktopApp) => {
                    this.appTile(item)
                  }, (item: DesktopApp) => item.key)
                }
                .width(this.px(TNT_CELL_W * (this.compact() ? 3 : 5)))
                .height(this.px(TNT_CELL_H))
                .alignItems(VerticalAlign.Top)
              }, (row: number) => `${row}`)
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }
          .width('100%')
          .layoutWeight(1)
          .constraintSize({ minHeight: 64 })
          .align(Alignment.TopStart)
        }
      }
    }
    .width(this.compact() ? '90%' : 690)
    .height(this.overlayHeight())
    .padding(25)
    .borderRadius(23)
    .backgroundColor(GLASS_BG)
    .backdropBlur(24)
    .border({ width: 1, color: '#66FFFFFF' })
    .shadow({ radius: 28, color: '#66000000', offsetX: 0, offsetY: 14 })
  }

  private capsuleDragData(text: string): UDC.UnifiedData {
    const plainText = new UDC.PlainText();
    plainText.abstract = '闪念胶囊';
    plainText.textContent = text;
    return new UDC.UnifiedData(plainText);
  }

  private readDragPayload(event?: DragEvent): DragPayload {
    const payload: DragPayload = { text: '', files: [] };
    if (!event) {
      return payload;
    }
    try {
      const records = event.getData().getRecords();
      for (const record of records) {
        const type = record.getType();
        if (type === UTD.UniformDataType.PLAIN_TEXT && payload.text.length === 0) {
          const plainText = record as UDC.PlainText;
          if (typeof plainText.textContent === 'string') {
            payload.text = plainText.textContent;
          }
        } else if (type === UTD.UniformDataType.FILE) {
          const file = record as UDC.File;
          if (typeof file.uri === 'string' && file.uri.length > 0) {
            payload.files.push(file.uri);
          }
        }
      }
    } catch (error) {
      this.notify('未能读取拖入的内容');
    }
    return payload;
  }

  private fileName(uri: string): string {
    try {
      const parts = decodeURIComponent(uri).split('/');
      return parts[parts.length - 1] || uri;
    } catch (error) {
      return uri;
    }
  }

  private payloadEmpty(payload: DragPayload): boolean {
    return payload.text.length === 0 && payload.files.length === 0;
  }

  private payloadText(payload: DragPayload): string {
    const parts: string[] = [];
    if (payload.text.length > 0) {
      parts.push(payload.text);
    }
    for (const uri of payload.files) {
      parts.push(uri);
    }
    return parts.join('\n');
  }

  private async copyTextToClipboard(text: string): Promise<boolean> {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      await pasteboard.getSystemPasteboard().setData(data);
      return true;
    } catch (error) {
      return false;
    }
  }

  private async copyUriToClipboard(uri: string): Promise<boolean> {
    try {
      const data = pasteboard.createUriData(uri);
      await pasteboard.getSystemPasteboard().setData(data);
      return true;
    } catch (error) {
      return false;
    }
  }

  private async addCapsuleNote(text: string, audio?: string, category: number = this.noteCategory): Promise<void> {
    const trimmed = text.trim().slice(0, 1000);
    if (trimmed.length === 0) {
      return;
    }
    const note: QuickNote = {
      id: Date.now(),
      text: trimmed,
      createdAt: new Date().toISOString(),
      done: false,
      important: false,
      category: category >= 0 && category <= 4 ? category : 0,
      audio: audio
    };
    this.notes = [note].concat(this.notes).slice(0, 100);
    this.noteFilter = 'active';
    this.notesDirty = true;
    await this.persistNotes();
  }

  private openCapsuleVoice(): void {
    this.notesOpen = false;
    this.searchOpen = false;
    this.dismissLegacyAiPanel();
    this.wallpaperOpen = false;
    this.bangOpen = false;
    this.selected = undefined;
    this.capsuleTranscript = '';
    this.capsuleVoiceError = '';
    this.showCapsuleFloat().then((opened: boolean) => {
      if (this.destroyed) {
        return;
      }
      if (!opened) {
        this.openCapsuleVoiceLegacy();
      }
    });
  }

  private openCapsuleVoiceLegacy(): void {
    this.capsuleVoiceOpen = true;
    this.startCapsuleRecording();
  }

  private closeCapsuleVoice(): void {
    if (this.capsuleRecording) {
      this.stopCapsuleRecording();
    }
    this.capsuleRequestId++;
    if (this.capsuleTimer >= 0) {
      clearInterval(this.capsuleTimer);
      this.capsuleTimer = -1;
    }
    if (this.capsuleRequest) {
      this.capsuleRequest.destroy();
      this.capsuleRequest = undefined;
    }
    this.capsuleVoiceOpen = false;
    this.capsuleStage = 'idle';
  }

  private async startCapsuleRecording(): Promise<void> {
    if (this.capsuleRecording || this.capsuleStage === 'transcribing') {
      return;
    }
    const requestId = ++this.capsuleRequestId;
    try {
      const result = await abilityAccessCtrl.createAtManager().requestPermissionsFromUser(
        getContext(this),
        ['ohos.permission.MICROPHONE']
      );
      const granted = result.authResults.length > 0 && result.authResults[0] === 0;
      if (requestId !== this.capsuleRequestId || this.destroyed || !this.capsuleVoiceOpen) {
        return;
      }
      if (!granted) {
        this.capsuleStage = 'error';
        this.capsuleVoiceError = '麦克风权限未开启，请在系统设置中允许桌面使用麦克风';
        return;
      }
      const path = `${getContext(this).filesDir}/capsule_voice_${Date.now()}.m4a`;
      const recorder = media.createAudioRecorder();
      this.capsuleRecorder = recorder;
      this.capsulePath = path;
      this.capsuleDraftPath = '';
      recorder.prepare({
        uri: `file://${path}`,
        audioEncoderMime: media.CodecMimeType.AUDIO_AAC,
        fileFormat: media.ContainerFormatType.CFT_MPEG_4A
      });
      recorder.start();
      this.capsuleRecording = true;
      this.capsuleStage = 'recording';
      this.capsuleSeconds = 0;
      this.capsuleVoiceError = '';
      if (this.capsuleTimer >= 0) {
        clearInterval(this.capsuleTimer);
      }
      this.capsuleTimer = setInterval(() => {
        this.capsuleSeconds += 1;
        if (this.capsuleSeconds >= 120) {
          this.stopCapsuleRecording();
        }
      }, 1000);
    } catch (error) {
      this.capsuleRecording = false;
      this.capsuleStage = 'error';
      const recorder = this.capsuleRecorder;
      this.capsuleRecorder = undefined;
      if (recorder) {
        try {
          recorder.release();
        } catch (releaseError) {
        }
      }
      if (this.capsulePath) {
        this.removeAudioFile(this.capsulePath);
        this.capsulePath = '';
      }
      this.capsuleVoiceError = `无法开始录音：${(error as BusinessError).message || '未知错误'}`;
    }
  }

  private stopCapsuleRecording(): void {
    if (this.capsuleTimer >= 0) {
      clearInterval(this.capsuleTimer);
      this.capsuleTimer = -1;
    }
    const recorder = this.capsuleRecorder;
    const path = this.capsulePath;
    this.capsuleRecorder = undefined;
    this.capsulePath = '';
    this.capsuleRecording = false;
    if (!recorder || !path) {
      return;
    }
    try {
      recorder.stop();
    } catch (error) {
      this.capsuleStage = 'error';
      this.capsuleVoiceError = `录音结束失败：${(error as BusinessError).message || '未知错误'}`;
      this.removeAudioFile(path);
      try {
        recorder.release();
      } catch (releaseError) {
      }
      return;
    }
    try {
      recorder.release();
    } catch (error) {
    }
    this.capsuleStage = 'transcribing';
    this.transcribeCapsule(path);
  }

  private async transcribeCapsule(path: string): Promise<void> {
    const requestId = ++this.capsuleRequestId;
    this.capsuleDraftPath = path;
    const fallback = `语音胶囊 · ${this.clock} 录制 ${this.capsuleSeconds} 秒（未转写）`;
    const finishWithFallback = async (reason: string): Promise<void> => {
      if (this.destroyed || requestId !== this.capsuleRequestId) {
        return;
      }
      this.capsuleVoiceError = reason;
      this.capsuleStage = 'error';
      await this.addCapsuleNote(fallback, path);
    };
    if (!this.aiConfig.apiKey || this.aiConfig.baseUrl.trim().length === 0) {
      await finishWithFallback('未配置语音转写服务，录音已存入胶囊；在 AI 设置中填写 OpenAI 兼容 API Key 后可自动转写');
      return;
    }
    const request = http.createHttp();
    this.capsuleRequest = request;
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
      if (this.destroyed || requestId !== this.capsuleRequestId) {
        return;
      }
      if (response.responseCode < 200 || response.responseCode >= 300) {
        throw new Error(`HTTP ${response.responseCode}`);
      }
      const result = typeof response.result === 'string' ? response.result : JSON.stringify(response.result);
      const transcript = JSON.parse(result) as AiTranscript;
      const text = transcript.text ? transcript.text.trim() : '';
      if (text.length > 0) {
        await this.addCapsuleNote(text, path);
        if (this.destroyed || requestId !== this.capsuleRequestId) {
          return;
        }
        this.capsuleTranscript = text;
        this.capsuleStage = 'saved';
        this.capsuleVoiceError = '';
        setTimeout(() => {
          if (!this.destroyed && this.capsuleStage === 'saved') {
            this.capsuleVoiceOpen = false;
            this.capsuleStage = 'idle';
          }
        }, 1800);
      } else {
        await finishWithFallback('没有识别到语音内容，录音已存入胶囊');
      }
    } catch (error) {
      await finishWithFallback(`语音转写失败（${(error as BusinessError).message || '网络错误'}），录音已存入胶囊`);
    } finally {
      if (this.capsuleRequest === request) {
        this.capsuleRequest = undefined;
      }
      try {
        request.destroy();
      } catch (error) {
      }
    }
  }

  private async dropIntoCapsule(event?: DragEvent): Promise<void> {
    const payload = this.readDragPayload(event);
    if (this.payloadEmpty(payload)) {
      event?.setResult(DragResult.DRAG_FAILED);
      return;
    }
    event?.setResult(DragResult.DRAG_SUCCESSFUL);
    await this.addCapsuleNote(this.payloadText(payload));
    this.closeOneStep();
    this.notify(payload.files.length > 0 ? '已收进闪念胶囊，文件路径随胶囊保存' : '文字已收进闪念胶囊');
  }

  private async dropOnApp(item: DesktopApp, event?: DragEvent): Promise<void> {
    const payload = this.readDragPayload(event);
    if (this.payloadEmpty(payload)) {
      event?.setResult(DragResult.DRAG_FAILED);
      return;
    }
    event?.setResult(DragResult.DRAG_SUCCESSFUL);
    this.closeOneStep();
    if (payload.text.length > 0) {
      const copied = await this.copyTextToClipboard(payload.text);
      await this.launch(item);
      this.notify(copied ? `已打开 ${item.name}，文字在剪贴板，可直接粘贴` : `已打开 ${item.name}，但文字复制失败`);
      return;
    }
    const copied = await this.copyUriToClipboard(payload.files[0]);
    await this.launch(item);
    this.notify(copied ? `已打开 ${item.name}，文件地址在剪贴板` : `已打开 ${item.name}，文件剪贴板不可用`);
  }

  private async dropOnAi(event?: DragEvent): Promise<void> {
    const payload = this.readDragPayload(event);
    if (this.payloadEmpty(payload)) {
      event?.setResult(DragResult.DRAG_FAILED);
      return;
    }
    const text = this.payloadText(payload);
    this.aiDraft = this.aiDraft.length > 0 ? `${this.aiDraft}\n${text}` : text;
    event?.setResult(DragResult.DRAG_SUCCESSFUL);
    this.closeOneStep();
    this.openAi();
    this.notify('已放入 AI 输入框');
  }

  private acceptCapsuleText(event?: DragEvent): void {
    const payload = this.readDragPayload(event);
    if (this.payloadEmpty(payload)) {
      event?.setResult(DragResult.DRAG_FAILED);
      return;
    }
    const text = this.payloadText(payload);
    this.aiDraft = this.aiDraft.length > 0 ? `${this.aiDraft}\n${text}` : text;
    event?.setResult(DragResult.DRAG_SUCCESSFUL);
    this.notify('已放入 AI 输入框');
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
      this.openWallpaperLibrary();
    } else if (this.padGestureFingers === 3 && dy < 0) {
      this.showTaskManager();
    }
  }

  private handleAiEdgeSwipe(event: TouchEvent): void {
    if (event.source === TOUCH_PAD_SOURCE) {
      return;
    }
    const fingers = event.touches ? event.touches.length : 0;
    hilog.info(0x0000, 'R3EDGE', 'type=%{public}d src=%{public}d fingers=%{public}d x=%{public}f w=%{public}f',
      event.type as number, event.source as number, fingers,
      fingers > 0 ? event.touches[0].screenX : -1, this.screenWidth);
    if (event.type === TouchType.Down) {
      if (fingers === 1 && event.touches[0].screenX > this.screenWidth - 48 && !this.aiPanelMounted) {
        this.aiSwipeStartX = event.touches[0].screenX;
        this.aiSwipeStartOffset = 0;
        this.aiSwipeActive = true;
        this.leftSwipeActive = false;
      } else if (fingers === 1 && event.touches[0].screenX < 48) {
        this.leftSwipeStartX = event.touches[0].screenX;
        this.leftSwipeOffset = 0;
        this.leftSwipeActive = true;
        this.aiSwipeActive = false;
      } else {
        this.aiSwipeActive = false;
        this.leftSwipeActive = false;
      }
      return;
    }
    if (!this.aiSwipeActive && !this.leftSwipeActive) {
      return;
    }
    if (event.type === TouchType.Up || event.type === TouchType.Cancel || fingers === 0) {
      hilog.info(0x0000, 'R3EDGE', 'up ai=%{public}d aiOff=%{public}f left=%{public}d leftOff=%{public}f',
        this.aiSwipeActive ? 1 : 0, this.aiSwipeStartOffset,
        this.leftSwipeActive ? 1 : 0, this.leftSwipeOffset);
      if (this.aiSwipeActive && this.aiSwipeStartOffset < -this.px(60)) {
        this.openAi();
      }
      if (this.leftSwipeActive) {
        if (this.leftSwipeOffset > this.px(60)) {
          this.openControlPanel();
        } else if (this.controlOpen && this.leftSwipeOffset < -this.px(60)) {
          this.closeControlPanel();
        }
      }
      this.aiSwipeActive = false;
      this.leftSwipeActive = false;
      this.aiSwipeStartOffset = 0;
      this.leftSwipeOffset = 0;
      return;
    }
    if (event.type !== TouchType.Move) {
      return;
    }
    if (this.aiSwipeActive) {
      const delta = event.touches[0].screenX - this.aiSwipeStartX;
      this.aiSwipeStartOffset = Math.min(0, this.px(delta));
    } else if (this.leftSwipeActive) {
      const delta = event.touches[0].screenX - this.leftSwipeStartX;
      this.leftSwipeOffset = Math.max(-this.px(120), this.px(delta));
    }
  }

  private cycleWallpaper(direction: number): void {
    const count = this.wallpapers.length;
    this.applyWallpaper((this.wallpaperIndex + direction + count) % count);
  }

  private async loadWallpaperStore(): Promise<void> {
    try {
      const store = await this.wpStorePromise;
      if (!store || this.destroyed) {
        return;
      }
      const stored = await store.get('wallpaper', '');
      if (this.destroyed || typeof stored !== 'string') {
        return;
      }
      const name = stored === 'wp-11.jpg' ? DEFAULT_WALLPAPER : stored;
      const index = this.wallpapers.indexOf(name);
      if (index >= 0) {
        this.wallpaperIndex = index;
        this.wallpaper = this.wallpapers[index];
        AppStorage.setOrCreate('duo_wallpaper_index', index);
        this.syncSystemWallpaper(this.wallpaper);
      }
    } catch (error) {
    }
  }

  private applyWallpaper(index: number): void {
    if (index < 0 || index >= this.wallpapers.length) {
      return;
    }
    if (index === this.wallpaperIndex && this.wallpaper === this.wallpapers[index]) {
      this.notify('当前壁纸已在使用');
      return;
    }
    this.wallpaperIndex = index;
    this.wallpaper = this.wallpapers[index];
    AppStorage.setOrCreate('duo_wallpaper_index', index);
    this.persistWallpaper(this.wallpaper);
    this.syncSystemWallpaper(this.wallpaper);
    this.notify(`壁纸已更换 · ${index + 1}/${this.wallpapers.length}`);
  }

  private async persistWallpaper(name: string): Promise<void> {
    try {
      const store = await this.wpStorePromise;
      if (!store) {
        return;
      }
      await store.put('wallpaper', name);
      await store.flush();
    } catch (error) {
    }
  }

  private openWallpaperLibrary(): void {
    this.wallpaperOpen = false;
    this.searchOpen = false;
    this.notesOpen = false;
    this.bangOpen = false;
    this.selected = undefined;
    setTimeout(() => {
      if (!this.destroyed) {
        this.wallpaperOpen = true;
      }
    }, 50);
  }

  private syncSystemWallpaper(name: string): void {
    try {
      getContext(this).resourceManager.getRawFd(name).then((raw) => {
        try {
          const source = image.createImageSource(raw.fd);
          source.createPixelMap().then((pixelMap: image.PixelMap) => {
            wallpaper.setImage(pixelMap, wallpaper.WallpaperType.WALLPAPER_SYSTEM).then(() => {
              return wallpaper.setImage(pixelMap, wallpaper.WallpaperType.WALLPAPER_LOCKSCREEN);
            }).then(() => {
              hilog.info(0x0000, 'duo-wallpaper', 'lock and home wallpaper synced: %{public}s', name);
              try {
                source.release();
              } catch (error) {
              }
            }).catch((err: BusinessError) => {
              hilog.warn(0x0000, 'duo-wallpaper', 'wallpaper sync refused: %{public}d', err.code);
              try {
                source.release();
              } catch (error) {
              }
            });
          }).catch(() => {
          });
        } catch (error) {
        }
      }).catch(() => {
      });
    } catch (error) {
    }
  }

  private noteCategoryFill(index: number): string {
    if (index === 1) {
      return '#D9766E';
    }
    if (index === 2) {
      return '#E09B57';
    }
    if (index === 3) {
      return '#6CA866';
    }
    if (index === 4) {
      return '#9174C6';
    }
    return '#6C90D9';
  }

  private noteCategoryDot(index: number): string {
    if (index === 1) {
      return '#DB6459';
    }
    if (index === 2) {
      return '#E8923F';
    }
    if (index === 3) {
      return '#5FA658';
    }
    if (index === 4) {
      return '#8D68C9';
    }
    return '#5B84DC';
  }

  private noteCategoryName(index: number): string {
    if (index === 1) {
      return '重要事项';
    }
    if (index === 2) {
      return '待办';
    }
    if (index === 3) {
      return '待发送';
    }
    if (index === 4) {
      return '灵感';
    }
    return '记事';
  }

  private noteCardFill(note: QuickNote): string {
    const category = note.category ?? 0;
    return (note.done === true ? '#66' : '#F2') + this.noteCategoryFill(category).substring(1);
  }

  private noteWaveHeight(index: number, seed: number): number {
    return this.px(4 + ((index * 5 + seed * 3) % 7) * 2);
  }

  private playNoteAudio(note: QuickNote): void {
    const path = note.audio ?? '';
    if (path.length === 0) {
      this.notify('这条胶囊没有录音');
      return;
    }
    this.releaseNotePlayer();
    const player = media.createAudioPlayer();
    this.notePlayer = player;
    this.notePlayingId = note.id;
    player.on('finish', () => {
      if (this.notePlayer === player) {
        this.releaseNotePlayer();
      } else {
        try {
          player.release();
        } catch (error) {
        }
      }
    });
    player.on('dataLoad', () => {
      try {
        player.play();
      } catch (error) {
      }
    });
    player.src = `file://${path}`;
  }

  private releaseNotePlayer(): void {
    const player = this.notePlayer;
    this.notePlayer = undefined;
    this.notePlayingId = -1;
    if (player !== undefined) {
      try {
        player.release();
      } catch (error) {
      }
    }
  }

  @Builder
  private capsuleLineIcon(kind: string, tint: string, size: number = 15) {
    Stack() {
      if (kind === 'trash') {
        Column()
          .width(size * 0.5)
          .height(size * 0.6)
          .border({ width: 1.1, color: tint })
          .borderRadius(2)
          .offset({ y: size * 0.13 })
        Column()
          .width(size * 0.72)
          .height(1.1)
          .backgroundColor(tint)
          .offset({ y: -size * 0.27 })
      } else if (kind === 'boom') {
        Column()
          .width(size * 0.9)
          .height(1.3)
          .backgroundColor(tint)
          .rotate({ angle: 45 })
        Column()
          .width(size * 0.9)
          .height(1.3)
          .backgroundColor(tint)
          .rotate({ angle: -45 })
        Column()
          .width(size * 0.9)
          .height(1.3)
          .backgroundColor(tint)
      } else if (kind === 'play') {
        Polygon({ width: size, height: size })
          .fill(tint)
          .points([[size * 0.24, size * 0.16], [size * 0.84, size * 0.5], [size * 0.24, size * 0.84]])
      } else if (kind === 'check') {
        Path()
          .width(size)
          .height(size)
          .commands(`M${size * 0.16} ${size * 0.54} L${size * 0.4} ${size * 0.78} L${size * 0.86} ${size * 0.26}`)
          .stroke(tint)
          .strokeWidth(1.5)
          .strokeLineCap(LineCapStyle.Round)
          .strokeLineJoin(LineJoinStyle.Round)
          .fill('#00000000')
      } else {
        Column()
          .width(1.4)
          .height(size * 0.86)
          .backgroundColor(tint)
          .rotate({ angle: 42 })
          .offset({ y: size * 0.02 })
        Column()
          .width(1.4)
          .height(size * 0.24)
          .backgroundColor(tint)
          .rotate({ angle: 42 })
          .offset({ x: size * 0.3, y: size * 0.32 })
      }
    }
    .width(size)
    .height(size)
  }

  @Builder
  private categoryBadge(slot: number, size: number) {
    Stack() {
      Circle()
        .width(size)
        .height(size)
        .fill('#FFFFFF')
      Circle()
        .width(size - 3)
        .height(size - 3)
        .fill(this.noteCategoryDot(slot))
      if (slot === 0) {
        Column({ space: Math.max(1, size * 0.08) }) {
          Column()
            .width(size * 0.32)
            .height(Math.max(1, size * 0.07))
            .borderRadius(1)
            .backgroundColor('#FFFFFF')
          Column()
            .width(size * 0.32)
            .height(Math.max(1, size * 0.07))
            .borderRadius(1)
            .backgroundColor('#FFFFFF')
        }
      } else if (slot === 1) {
        Column({ space: Math.max(1, size * 0.07) }) {
          Column()
            .width(Math.max(2, size * 0.1))
            .height(size * 0.3)
            .borderRadius(1)
            .backgroundColor('#FFFFFF')
          Circle()
            .width(Math.max(2, size * 0.1))
            .height(Math.max(2, size * 0.1))
            .fill('#FFFFFF')
        }
      } else if (slot === 2) {
        Path()
          .width(size)
          .height(size)
          .commands(`M${size * 0.26} ${size * 0.5} L${size * 0.42} ${size * 0.68} L${size * 0.74} ${size * 0.32}`)
          .stroke('#FFFFFF')
          .strokeWidth(Math.max(1.4, size * 0.09))
          .strokeLineCap(LineCapStyle.Round)
          .strokeLineJoin(LineJoinStyle.Round)
          .fill('#00000000')
      } else if (slot === 3) {
        Column()
          .width(size * 0.44)
          .height(size * 0.32)
          .border({ width: Math.max(1.4, size * 0.07), color: '#FFFFFF' })
          .borderRadius(size * 0.12)
          .offset({ y: -size * 0.04 })
      } else {
        Column({ space: Math.max(1, size * 0.05) }) {
          Circle()
            .width(size * 0.34)
            .height(size * 0.34)
            .fill('#00000000')
            .stroke('#FFFFFF')
            .strokeWidth(Math.max(1.2, size * 0.07))
          Column()
            .width(Math.max(1.4, size * 0.07))
            .height(size * 0.1)
            .backgroundColor('#FFFFFF')
        }
      }
    }
    .width(size)
    .height(size)
  }

  @Builder
  private capsuleCategoryChooser() {
    Row({ space: 10 }) {
      ForEach([0, 1, 2, 3, 4], (slot: number) => {
        Column({ space: 5 }) {
          Stack() {
            this.categoryBadge(slot, this.noteCategory === slot ? this.px(22) : this.px(18))
          }
          .width(this.px(24))
          .height(this.px(24))
          Text(this.noteCategoryName(slot))
            .fontSize(9)
            .fontColor(this.noteCategory === slot ? PANEL_INK : PANEL_MUTED)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Center)
        .onClick(() => {
          this.noteCategory = slot;
        })
      }, (slot: number) => `note-cat-${slot}`)
    }
    .width('100%')
    .margin({ top: 10 })
  }

  @Builder
  private capsuleCard(note: QuickNote) {
    Column() {
      Row() {
        ForEach([0, 1, 2, 3, 4], (slot: number) => {
          this.categoryBadge(slot, this.px(15))
        }, (slot: number) => `card-dot-${note.id}-${slot}`)
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
      .offset({ y: -this.px(21) })
      .zIndex(2)

      Text(note.text)
        .fontSize(13)
        .lineHeight(19)
        .fontColor('#FFFFFF')
        .maxLines(4)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
        .margin({ top: 0 })

      Row() {
        Row() {
          ForEach([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17], (bar: number) => {
            Column()
              .width(2)
              .height(this.noteWaveHeight(bar, note.id % 7))
              .borderRadius(1)
              .backgroundColor('#73FFFFFF')
          }, (bar: number) => `card-wave-${note.id}-${bar}`)
        }
        .layoutWeight(1)
        .justifyContent(FlexAlign.SpaceBetween)
        .alignItems(VerticalAlign.Center)

        Text(this.noteTime(note.updatedAt || note.createdAt))
          .fontSize(9)
          .fontColor('#A6FFFFFF')
          .margin({ left: 8 })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .margin({ top: 8 })

      Row() {
        Row() {
          Column() {
            this.capsuleLineIcon('trash', '#FFFFFF')
          }
          .layoutWeight(1)
          .height(28)
          .justifyContent(FlexAlign.Center)
          .onClick(() => {
            if (this.hoverNoteId === note.id) {
              this.deleteNote(note.id);
            }
          })
          Column()
            .width(1)
            .height(12)
            .backgroundColor('#2EFFFFFF')
          Column() {
            this.capsuleLineIcon('boom', '#FFFFFF')
          }
          .layoutWeight(1)
          .height(28)
          .justifyContent(FlexAlign.Center)
          .onClick(() => {
            if (this.hoverNoteId === note.id) {
              this.openBigBang(note.text);
            }
          })
          Column()
            .width(1)
            .height(12)
            .backgroundColor('#2EFFFFFF')
          Column() {
            this.capsuleLineIcon(this.notePlayingId === note.id ? 'check' : 'play', '#FFFFFF')
          }
          .layoutWeight(1)
          .height(28)
          .justifyContent(FlexAlign.Center)
          .opacity((note.audio ?? '').length > 0 ? 1 : 0.35)
          .onClick(() => {
            if (this.hoverNoteId === note.id) {
              this.playNoteAudio(note);
            }
          })
          Column()
            .width(1)
            .height(12)
            .backgroundColor('#2EFFFFFF')
          Column() {
            this.capsuleLineIcon('check', '#FFFFFF')
          }
          .layoutWeight(1)
          .height(28)
          .justifyContent(FlexAlign.Center)
          .onClick(() => {
            if (this.hoverNoteId === note.id) {
              this.toggleNote(note.id);
            }
          })
          Column()
            .width(1)
            .height(12)
            .backgroundColor('#2EFFFFFF')
          Column() {
            this.capsuleLineIcon('flag', '#FFFFFF')
          }
          .layoutWeight(1)
          .height(28)
          .justifyContent(FlexAlign.Center)
          .onClick(() => {
            if (this.hoverNoteId === note.id) {
              this.toggleImportant(note.id);
            }
          })
          Column()
            .width(1)
            .height(12)
            .backgroundColor('#2EFFFFFF')
          Column() {
            this.capsuleLineIcon('edit', '#FFFFFF')
          }
          .layoutWeight(1)
          .height(28)
          .justifyContent(FlexAlign.Center)
          .onClick(() => {
            if (this.hoverNoteId === note.id) {
              this.editNote(note);
            }
          })
        }
        .layoutWeight(1)
        .opacity(this.hoverNoteId === note.id ? 0.96 : 0)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .margin({ top: 7 })
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 12, bottom: 11 })
    .margin({ bottom: 10 })
    .borderRadius(22)
    .backgroundColor(this.noteCardFill(note))
    .backdropBlur(16)
    .border({ width: 1, color: note.important === true ? '#8CFFFFFF' : '#40FFFFFF' })
    .shadow({ radius: this.px(14), color: '#33000000', offsetX: 0, offsetY: this.px(4) })
    .opacity(note.done === true ? 0.66 : 1)
    .draggable(true)
    .gesture(LongPressGesture({ duration: 480 })
      .onAction(() => this.openBigBang(note.text)))
    .onDragStart((event: DragEvent) => {
      this.summonOneStep();
      event.setData(this.capsuleDragData(note.text));
      return { extraInfo: note.id.toString() };
    })
    .onDragEnd((event: DragEvent) => {
      setTimeout(() => {
        if (!this.destroyed) {
          this.closeOneStep();
        }
      }, 260);
    })
    .onHover((isHover: boolean) => {
      this.hoverNoteId = isHover ? note.id : -1;
    })
  }

  private discardCapsuleDraft(): void {
    if (this.capsuleRecording) {
      this.capsuleRequestId++;
      if (this.capsuleTimer >= 0) {
        clearInterval(this.capsuleTimer);
        this.capsuleTimer = -1;
      }
      const recorder = this.capsuleRecorder;
      this.capsuleRecorder = undefined;
      this.capsuleRecording = false;
      if (recorder) {
        try {
          recorder.stop();
          recorder.release();
        } catch (error) {
        }
      }
    }
    if (this.capsulePath) {
      this.removeAudioFile(this.capsulePath);
      this.capsulePath = '';
    }
    if (this.capsuleDraftPath) {
      this.removeAudioFile(this.capsuleDraftPath);
      this.capsuleDraftPath = '';
    }
    this.capsuleTranscript = '';
    this.capsuleSeconds = 0;
    this.capsuleStage = 'idle';
    this.capsuleVoiceError = '';
  }

  private playCapsuleDraft(): void {
    if (this.capsuleDraftPath.length === 0 || this.capsuleRecording) {
      return;
    }
    this.releaseNotePlayer();
    const player = media.createAudioPlayer();
    this.notePlayer = player;
    this.notePlayingId = 0;
    player.on('finish', () => {
      if (this.notePlayer === player) {
        this.releaseNotePlayer();
      } else {
        try {
          player.release();
        } catch (error) {
        }
      }
    });
    player.on('dataLoad', () => {
      try {
        player.play();
      } catch (error) {
      }
    });
    player.src = `file://${this.capsuleDraftPath}`;
  }

  @Builder
  private capsuleVoicePanel() {
    Column({ space: this.px(10) }) {
      Row() {
        Image($rawfile('sm-pills.png'))
          .width(24)
          .height(24)
        Text('闪念胶囊')
          .fontSize(14)
          .fontColor(PANEL_INK)
          .fontWeight(FontWeight.Medium)
          .fontFamily(TNT_FONT_FAMILY)
          .margin({ left: 8 })
        Blank()
        Text('胶囊列表')
          .fontSize(10)
          .fontColor(PANEL_MUTED)
          .padding({ left: 10, right: 10, top: 6, bottom: 6 })
          .borderRadius(9)
          .backgroundColor('#0F000000')
          .onClick(() => {
            this.capsuleVoiceOpen = false;
            if (this.capsuleRecording) {
              this.stopCapsuleRecording();
            }
            this.openNotes();
          })
        Text('关闭')
          .fontSize(10)
          .fontColor(PANEL_MUTED)
          .padding({ left: 10, right: 10, top: 6, bottom: 6 })
          .borderRadius(9)
          .backgroundColor('#0F000000')
          .margin({ left: 8 })
          .onClick(() => this.closeCapsuleVoice())
      }
      .width('100%')

      Row({ space: this.px(6) }) {
        ForEach([0, 1, 2, 3, 4], (slot: number) => {
          this.categoryBadge(slot, this.px(16))
        }, (slot: number) => `voice-dot-${slot}`)
      }
      .margin({ top: this.px(2), bottom: this.px(-6) })
      .zIndex(2)

      Column() {
        Blank()
        Text(this.capsuleRecording ? this.capsuleTimerLabel() : (this.capsuleStage === 'transcribing' ?
          '正在转写…' : (this.capsuleStage === 'saved' ? '已生成胶囊' : '轻触说话，记下这一闪念')))
          .fontSize(this.capsuleRecording ? this.px(20) : this.px(13))
          .fontWeight(FontWeight.Medium)
          .fontColor('#FFFFFF')
        if (!this.capsuleRecording) {
          Text(this.capsuleStageLabel())
            .fontSize(this.px(9))
            .fontColor('#BFFFFFFF')
            .margin({ top: this.px(3) })
        }
        Row({ space: this.px(18) }) {
          Column() {
            this.capsuleLineIcon('trash', '#FFFFFF', this.px(15))
          }
          .width(this.px(30))
          .height(this.px(30))
          .justifyContent(FlexAlign.Center)
          .opacity(this.capsuleRecording || this.capsuleTranscript.length > 0 ? 0.92 : 0.4)
          .onClick(() => this.discardCapsuleDraft())
          Column() {
            this.capsuleLineIcon('boom', '#FFFFFF', this.px(15))
          }
          .width(this.px(30))
          .height(this.px(30))
          .justifyContent(FlexAlign.Center)
          .opacity(this.capsuleTranscript.length > 0 ? 0.92 : 0.4)
          .onClick(() => this.openBigBang(this.capsuleTranscript))
          Column() {
            this.capsuleLineIcon('play', '#FFFFFF', this.px(15))
          }
          .width(this.px(30))
          .height(this.px(30))
          .justifyContent(FlexAlign.Center)
          .opacity(this.capsuleDraftPath.length > 0 && !this.capsuleRecording ? 0.92 : 0.4)
          .onClick(() => this.playCapsuleDraft())
          Column() {
            this.capsuleLineIcon('copy', '#FFFFFF', this.px(15))
          }
          .width(this.px(30))
          .height(this.px(30))
          .justifyContent(FlexAlign.Center)
          .opacity(this.capsuleTranscript.length > 0 ? 0.92 : 0.4)
          .onClick(() => {
            this.copyTextToClipboard(this.capsuleTranscript).then((copied: boolean) => {
              if (!this.destroyed) {
                this.notify(copied ? '文字已复制' : '复制失败');
              }
            });
          })
        }
        .margin({ top: this.px(7) })
        Row() {
          ForEach([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27], (bar: number) => {
            Column()
              .width(this.px(3))
              .height(this.noteWaveHeight(bar, this.capsuleRecording ? this.capsuleSeconds : 2))
              .borderRadius(this.px(2))
              .backgroundColor('#66FFFFFF')
          }, (bar: number) => `voice-wave-${bar}`)
        }
        .width('100%')
        .justifyContent(FlexAlign.SpaceBetween)
        .margin({ top: this.px(6), bottom: this.px(9) })
      }
      .width('100%')
      .height(this.px(112))
      .justifyContent(FlexAlign.Center)
      .borderRadius(this.px(30))
      .backgroundColor(('#CC' + this.noteCategoryFill(this.noteCategory).substring(1)))
      .backdropBlur(18)
      .border({ width: 1, color: '#59FFFFFF' })
      .shadow({ radius: this.px(18), color: '#33000000', offsetX: 0, offsetY: this.px(6) })
      .onClick(() => {
        if (this.capsuleRecording) {
          this.stopCapsuleRecording();
        } else if (this.capsuleStage !== 'transcribing') {
          this.capsuleTranscript = '';
          this.capsuleVoiceError = '';
          this.startCapsuleRecording();
        }
      })

      Row({ space: this.px(14) }) {
        ForEach([0, 1, 2, 3, 4], (slot: number) => {
          Column({ space: this.px(4) }) {
            Stack() {
              Circle()
                .width(this.noteCategory === slot ? this.px(22) : this.px(18))
                .height(this.noteCategory === slot ? this.px(22) : this.px(18))
                .fill(this.noteCategoryDot(slot))
              if (this.noteCategory === slot) {
                Circle()
                  .width(this.px(6))
                  .height(this.px(6))
                  .fill('#FFFFFF')
              }
            }
            .width(this.px(24))
            .height(this.px(24))
            Text(this.noteCategoryName(slot))
              .fontSize(this.px(9))
              .fontColor(this.noteCategory === slot ? PANEL_INK : PANEL_MUTED)
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Center)
          .onClick(() => {
            this.noteCategory = slot;
          })
        }, (slot: number) => `voice-cat-${slot}`)
      }
      .width('100%')
      .padding({ top: this.px(8), bottom: this.px(2) })

      if (this.capsuleVoiceError.length > 0) {
        Text(this.capsuleVoiceError)
          .fontSize(this.px(10))
          .fontColor('#B3261E')
          .lineHeight(this.px(16))
          .width('100%')
      }

      if (this.capsuleTranscript.length > 0) {
        Text(this.capsuleTranscript)
          .fontSize(this.px(12))
          .fontColor(PANEL_INK)
          .lineHeight(this.px(19))
          .width('100%')
          .padding(this.px(11))
          .borderRadius(this.px(12))
          .backgroundColor('#0F000000')
      }
    }
    .width(this.compact() ? '88%' : this.px(430))
    .padding(this.px(20))
    .borderRadius(this.px(24))
    .backgroundColor(GLASS_BG)
    .backdropBlur(24)
    .border({ width: 1, color: '#66FFFFFF' })
    .shadow({ radius: this.px(34), color: '#73000000', offsetX: 0, offsetY: this.px(14) })
  }

  private capsuleTimerLabel(): string {
    const mm = Math.floor(this.capsuleSeconds / 60);
    const ss = this.capsuleSeconds % 60;
    return `${this.pad(mm)}:${this.pad(ss)}`;
  }

  private capsuleStageLabel(): string {
    if (this.capsuleStage === 'recording') {
      return '正在录音 · 再次点击停止，停止后自动转写为胶囊';
    } else if (this.capsuleStage === 'transcribing') {
      return '正在转写语音…';
    } else if (this.capsuleStage === 'saved') {
      return '已生成闪念胶囊';
    } else if (this.capsuleStage === 'error') {
      return '录音已保存在胶囊中';
    }
    return '点击开始录音，停止后自动转写';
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
            .fontColor(PANEL_INK)
            .fontWeight(FontWeight.Medium)
          Text('灵感先装进来，稍后再慢慢整理')
            .fontSize(11)
            .fontColor(PANEL_MUTED)
            .margin({ top: 4 })
        }
        .alignItems(HorizontalAlign.Start)
        .margin({ left: 11 })

        Blank()

        Button('收起')
          .onClick(() => { this.notesOpen = false; })
        .fontSize(11)
        .fontColor(PANEL_INK)
        .backgroundColor('#0A000000')
        .borderRadius(10)
        .height(32)
        .padding({ left: 11, right: 11 })
      }
      .width('100%')

      Row() {
        Button(`进行中 · ${this.activeNoteCount()}`)
          .onClick(() => { this.noteFilter = 'active'; })
        .fontSize(11)
        .fontColor(this.noteFilter === 'active' ? Color.White : PANEL_MUTED)
        .backgroundColor(this.noteFilter === 'active' ? '#E67189DD' : '#08000000')
        .borderRadius(10)
        .height(32)
        .layoutWeight(1)
        Button(`已完成 · ${this.doneNoteCount()}`)
          .onClick(() => { this.noteFilter = 'done'; })
        .fontSize(11)
        .fontColor(this.noteFilter === 'done' ? Color.White : PANEL_MUTED)
        .backgroundColor(this.noteFilter === 'done' ? '#E67189DD' : '#08000000')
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
            .fontColor(PANEL_FAINT)
        }
        .width('100%')

        TextArea({ placeholder: '此刻想到了什么？', text: this.noteDraft })
          .width('100%')
          .height(78)
          .maxLength(1000)
          .backgroundColor('#08000000')
          .borderRadius(16)
          .fontColor(PANEL_INK)
          .fontSize(14)
          .placeholderColor(PANEL_FAINT)
          .margin({ top: 9 })
          .onChange((value: string) => {
            this.noteDraft = value
          })

        this.capsuleCategoryChooser()

        Row() {
          if (this.editingNoteId !== undefined) {
            Button('取消编辑')
              .onClick(() => { this.cancelNoteEdit(); })
            .fontSize(11)
            .fontColor(PANEL_MUTED)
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
      .backgroundColor('#147189DD')
      .border({ width: 1, color: '#508FA9FF' })

      Row() {
        Text(this.noteFilter === 'active' ? '进行中的闪念' : '已完成的闪念')
          .fontSize(11)
          .fontColor(PANEL_MUTED)
        Blank()
        Text('本机保存')
          .fontSize(10)
          .fontColor(PANEL_FAINT)
      }
      .width('100%')
      .margin({ top: 16, bottom: 9 })

      Scroll() {
        Column() {
          if (this.filteredNotes().length === 0) {
            Column() {
              Text(this.noteFilter === 'active' ? '还没有未完成的闪念' : '还没有完成的闪念')
                .fontSize(13)
                .fontColor(PANEL_INK)
              Text(this.noteFilter === 'active' ? '写下灵感，点击收进胶囊' : '处理完后可以在这里回看')
                .fontSize(11)
                .fontColor(PANEL_FAINT)
                .margin({ top: 8 })
            }
            .width('100%')
            .padding({ top: 28, bottom: 28 })
          }
          ForEach(this.filteredNotes(), (note: QuickNote) => {
            this.capsuleCard(note)
          }, (note: QuickNote) =>
          `${note.id}-${note.done ? 1 : 0}-${note.important ? 1 : 0}-${note.text}`)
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
        .fontColor(PANEL_FAINT)
        .margin({ top: 10 })
    }
    .width(this.compact() ? '92%' : 460)
    .height(this.overlayHeight())
    .padding(22)
    .margin({ right: 16 })
    .borderRadius(25)
    .backgroundColor(GLASS_BG)
    .backdropBlur(24)
    .linearGradient({ angle: 180, colors: [['#0F000000', 0.0], ['#00000000', 0.30]] })
    .border({ width: 1, color: '#66FFFFFF' })
    .shadow({ radius: 30, color: '#77000000', offsetX: -8, offsetY: 16 })
  }

  @Builder
  private wallpaperPanel() {
    Column() {
      Row() {
        Image($rawfile('smartisan-mark.png'))
          .width(30)
          .height(30)
          .borderRadius(9)
          .shadow({ radius: 8, color: '#33000000', offsetX: 0, offsetY: 2 })
        Column() {
          Text('壁纸库')
            .fontSize(22)
            .fontColor(PANEL_INK)
            .fontWeight(FontWeight.Medium)
          Text('坚果 R1 官方 TNT 壁纸 · 不支持自定义图片')
            .fontSize(11)
            .fontColor(PANEL_MUTED)
            .margin({ top: 4 })
        }
        .alignItems(HorizontalAlign.Start)
        .margin({ left: 11 })

        Blank()

        Text(`${this.wallpaperIndex + 1} / ${this.wallpapers.length}`)
          .fontSize(11)
          .fontColor(PANEL_FAINT)
          .margin({ right: 12 })
        Button('收起')
          .onClick(() => { this.wallpaperOpen = false; })
          .fontSize(11)
          .fontColor(PANEL_INK)
          .backgroundColor('#0F000000')
          .borderRadius(10)
          .height(32)
          .padding({ left: 13, right: 13 })
      }
      .width('100%')

      Scroll() {
        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, alignItems: ItemAlign.Start }) {
          ForEach(this.wallpapers, (name: string, index: number) => {
            Column() {
              Stack({ alignContent: Alignment.TopEnd }) {
                Image($rawfile(name))
                  .width(this.px(this.compact() ? 104 : 172))
                  .height(this.px(this.compact() ? 59 : 97))
                  .borderRadius(this.px(9))
                  .objectFit(ImageFit.Cover)
                  .border({
                    width: this.px(2),
                    color: index === this.wallpaperIndex ? '#E65B7BD5' : '#00000000'
                  })
                  .shadow({ radius: this.px(7), color: '#40000000', offsetX: 0, offsetY: this.px(3) })
                if (index === this.wallpaperIndex) {
                  Text('使用中')
                    .fontSize(this.px(9))
                    .fontColor('#FFFFFF')
                    .backgroundColor('#C25B6FD8')
                    .borderRadius(this.px(7))
                    .padding({ left: this.px(6), right: this.px(6), top: this.px(3), bottom: this.px(3) })
                    .margin({ top: this.px(6), right: this.px(6) })
                }
              }
            }
            .width(this.px(this.compact() ? 104 : 172))
            .margin({ right: this.px(11), bottom: this.px(11) })
            .onClick(() => this.applyWallpaper(index))
          }, (name: string) => name)
        }
        .width('100%')
      }
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .margin({ top: 18 })

      Text('壁纸与桌面同源：切换后写入本机设置，重启后锁屏与桌面保持同一张。')
        .fontSize(10)
        .fontColor(PANEL_FAINT)
        .margin({ top: 10 })
    }
    .width(this.compact() ? '94%' : 1000)
    .height('88%')
    .padding(24)
    .borderRadius(24)
    .backgroundColor(GLASS_BG)
    .backdropBlur(24)
    .linearGradient({ angle: 160, colors: [['#0F000000', 0.0], ['#08000000', 1.0]] })
    .border({ width: 1, color: '#66FFFFFF' })
    .shadow({ radius: 40, color: '#99000000', offsetX: 0, offsetY: 20 })
    .hitTestBehavior(HitTestMode.Default)
  }

  @Builder
  private appDetails(item: DesktopApp) {
    Column() {
      this.appIcon(item, 66)
      Text(item.name)
        .fontSize(22)
        .fontColor(PANEL_INK)
        .fontWeight(FontWeight.Medium)
        .margin({ top: 15 })
      Text(item.bundleName)
        .fontSize(11)
        .fontColor(PANEL_MUTED)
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
        .fontColor(PANEL_INK)
        .backgroundColor('#0D000000')
        .borderRadius(11)
        .height(39)
        .margin({ left: 10 })
      }
      .margin({ top: 23 })
    }
    .width(this.compact() ? '88%' : 430)
    .padding(26)
    .borderRadius(21)
    .backgroundColor(GLASS_BG)
    .backdropBlur(24)
    .border({ width: 1, color: '#66FFFFFF' })
    .shadow({ radius: 28, color: '#66000000', offsetX: 0, offsetY: 14 })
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
            .fontColor(PANEL_INK)
            .fontWeight(FontWeight.Medium)
            .margin({ top: 5 })
        }
        .layoutWeight(1)
        Text('×')
          .fontSize(24)
          .fontColor(PANEL_INK)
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
        .fontColor(PANEL_MUTED)
        .margin({ top: 20 })

      Button(this.crossDevice.discoveryEnabled ? '关闭局域网发现' : '开启局域网发现')
        .width('100%')
        .height(40)
        .fontSize(12)
        .backgroundColor(this.crossDevice.discoveryEnabled ? '#12C92A32' : '#202329')
        .fontColor(this.crossDevice.discoveryEnabled ? '#C92A32' : '#FFFFFF')
        .margin({ top: 12 })
        .onClick(() => {
          void CrossDeviceService.setDiscoveryEnabled(!this.crossDevice.discoveryEnabled).catch((error: Error) => {
            this.notify(error.message || '局域网发现设置失败');
          });
        })
      Text(this.crossDevice.discoveryStatus)
        .fontSize(10)
        .fontColor(PANEL_MUTED)
        .width('100%')
        .margin({ top: 6 })

      if (this.crossDevice.discoveredDevices.length > 0) {
        Text('已发现手机')
          .fontSize(11)
          .fontColor(PANEL_INK)
          .fontWeight(FontWeight.Medium)
          .width('100%')
          .margin({ top: 12, bottom: 6 })
        ForEach(this.crossDevice.discoveredDevices.slice(0, 4), (device: CrossDeviceDiscoveredDevice) => {
          Row() {
            Column() {
              Text(device.name)
                .fontSize(11)
                .fontColor(PANEL_INK)
              Text(device.address)
                .fontSize(9)
                .fontColor(PANEL_MUTED)
                .margin({ top: 2 })
            }
            .layoutWeight(1)
            Text('待配对')
              .fontSize(10)
              .fontColor(PANEL_MUTED)
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 9, bottom: 9 })
          .margin({ top: 5 })
          .borderRadius(10)
          .backgroundColor('#0F000000')
        })
      }

      Column() {
        Text('手机配对码')
          .fontSize(10)
          .fontColor(PANEL_MUTED)
        Text(this.crossDevice.pairingCode || '正在生成…')
          .fontSize(28)
          .fontColor(PANEL_INK)
          .fontWeight(FontWeight.Bold)
          .letterSpacing(4)
          .margin({ top: 4 })
        Text('手机与电脑连接同一局域网，在 Revolution 手机伴端中可自动发现电脑，也可手动输入 IP；配对仍需输入此配对码。桌面监听端口 18081，发现端口 18082。')
          .fontSize(11)
          .fontColor(PANEL_MUTED)
          .lineHeight(18)
          .margin({ top: 9 })
      }
      .width('100%')
      .padding(17)
      .margin({ top: 16 })
      .borderRadius(16)
      .backgroundColor('#0F000000')
      .border({ width: 1, color: '#1A000000' })

      Row() {
        Text(this.crossDevice.paired ? `已连接 · ${this.crossDevice.phoneName}` : '尚未配对手机')
          .fontSize(12)
          .fontColor(this.crossDevice.paired ? '#1F8A4C' : '#4A4E55')
          .layoutWeight(1)
        if (this.crossDevice.paired) {
          Text('刷新应用')
            .fontSize(11)
            .fontColor('#C92A32')
            .padding({ left: 10, right: 10, top: 6, bottom: 6 })
            .borderRadius(8)
            .backgroundColor('#12C92A32')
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
          .fontColor(PANEL_INK)
          .fontWeight(FontWeight.Medium)
          .margin({ top: 20, bottom: 8 })

        Scroll() {
          Column({ space: 7 }) {
            if (this.crossDevice.apps.length === 0) {
              Text('等待手机返回应用列表…')
                .fontSize(11)
                .fontColor(PANEL_MUTED)
                .width('100%')
                .padding({ top: 18, bottom: 18 })
                .textAlign(TextAlign.Center)
            }
            ForEach(this.crossDevice.apps, (app: CrossDeviceApp) => {
              Row() {
                Text(app.name)
                  .fontSize(12)
                  .fontColor(PANEL_INK)
                  .layoutWeight(1)
                Text('打开')
                  .fontSize(11)
                  .fontColor('#C92A32')
                  .padding({ left: 13, right: 13, top: 6, bottom: 6 })
                  .borderRadius(8)
                  .backgroundColor('#10C92A32')
                  .onClick(() => {
                    CrossDeviceService.launchApp(app);
                    this.notify(`已请求打开 ${app.name}`);
                  })
              }
              .width('100%')
              .padding({ left: 13, right: 10, top: 10, bottom: 10 })
              .borderRadius(11)
              .backgroundColor('#0F000000')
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
          .fontColor('#1F8A4C')
          .margin({ top: 12 })
      }
      if (this.crossDevice.receivedPath.length > 0) {
        Button('导出最近接收文件')
          .width('100%')
          .height(38)
          .fontSize(11)
          .margin({ top: 8 })
          .backgroundColor('#12C92A32')
          .fontColor('#C92A32')
          .onClick(() => this.exportCrossDeviceFile())
      }
      Text('当前支持局域网发现、配对、双向文件传输、在桌面请求打开手机应用。远程画面与输入注入仍需系统级能力，尚未作为已验证功能。')
        .fontSize(10)
        .fontColor(PANEL_MUTED)
        .lineHeight(16)
        .margin({ top: 12 })
      Text('发现功能使用项目开放的 UDP 协议，不等同于华为分享、CastEngine 或私有软总线；其他平台需实现同一协议或使用伴端应用。')
        .fontSize(10)
        .fontColor(PANEL_MUTED)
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
    .backgroundColor(GLASS_BG)
    .backdropBlur(24)
    .border({ width: 1, color: '#66FFFFFF' })
    .shadow({ radius: 28, color: '#66000000', offsetX: -8, offsetY: 0 })
  }

  @Builder
  private aiPanel() {
    Column() {
      Row() {
        Text('REVOLUTION III  /  AI')
          .fontSize(10)
          .fontColor(PANEL_MUTED)
          .letterSpacing(1.2)
          .layoutWeight(1)
        Text('×')
          .fontSize(23)
          .fontColor(PANEL_INK)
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
          .fontColor(this.aiTab === 'chat' ? '#FFFFFF' : PANEL_MUTED)
          .backgroundColor(this.aiTab === 'chat' ? ACCENT : PANEL_CHIP)
          .borderRadius(8)
          .padding({ left: 16, right: 16, top: 7, bottom: 7 })
          .onClick(() => {
            this.aiTab = 'chat';
            this.aiError = '';
          })
        Text('API 设置')
          .fontSize(12)
          .fontColor(this.aiTab === 'settings' ? '#FFFFFF' : PANEL_MUTED)
          .backgroundColor(this.aiTab === 'settings' ? ACCENT : PANEL_CHIP)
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
                  .fontColor(PANEL_INK)
                  .fontWeight(FontWeight.Medium)
                Text('云端流式讨论 · 键盘/语音双模 · 自动附加项目上下文')
                  .fontSize(11)
                  .fontColor(PANEL_MUTED)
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
                  .fontColor(PANEL_MUTED)
                  .margin({ bottom: 4 })
                Text(message.content || (message.role === 'assistant' ? '思考中…' : ''))
                  .fontSize(12)
                  .fontColor(message.role === 'user' ? '#FFFFFF' : PANEL_INK)
                  .backgroundColor(message.role === 'user' ? '#2E4A6E' : '#0F000000')
                  .borderRadius(12)
                  .padding({ left: 12, right: 12, top: 10, bottom: 10 })
                  .copyOption(CopyOptions.LocalDevice)
              }
              .width('100%')
              .alignItems(message.role === 'user' ? HorizontalAlign.End : HorizontalAlign.Start)
            }, (message: AiMessage) => `${message.id}-${message.content.length}`)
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
          .backgroundColor('#0F000000')
          .borderRadius(12)
          .fontSize(12)
          .fontColor(PANEL_INK)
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
            .fontColor(this.voiceRecording ? '#B3261E' : PANEL_INK)
            .border({ width: 1, color: this.voiceRecording ? '#B3261E' : '#1F000000' })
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
            .fontColor(PANEL_MUTED)
            .margin({ top: 6 })
        }
      } else {
        Scroll() {
          Column() {
            Text('API 服务商')
              .fontSize(10)
              .fontColor(PANEL_MUTED)
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(AI_PROVIDERS, (provider: AiProvider) => {
                Text(provider.name)
                  .fontSize(10)
                  .fontColor(this.aiConfig.provider === provider.id ? Color.White : PANEL_INK)
                  .backgroundColor(this.aiConfig.provider === provider.id ? ACCENT : PANEL_CHIP)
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
              .fontColor(PANEL_MUTED)
              .margin({ top: 6 })
            Text('API 地址')
              .fontSize(10)
              .fontColor(PANEL_MUTED)
            TextInput({ placeholder: 'https://api.openai.com/v1', text: this.aiConfig.baseUrl })
              .width('100%')
              .height(42)
              .margin({ top: 4 })
              .padding({ left: 11, right: 11 })
              .backgroundColor('#0F000000')
              .borderRadius(9)
              .fontSize(11)
              .fontColor(PANEL_INK)
              .onChange((value: string) => {
                this.aiConfig.baseUrl = value;
              })
            Text('API Key')
              .fontSize(10)
              .fontColor(PANEL_MUTED)
              .margin({ top: 12 })
            TextInput({ placeholder: '只保存在本机', text: this.aiConfig.apiKey })
              .width('100%')
              .height(42)
              .margin({ top: 4 })
              .padding({ left: 11, right: 11 })
              .backgroundColor('#0F000000')
              .borderRadius(9)
              .fontSize(11)
              .fontColor(PANEL_INK)
              .type(InputType.Password)
              .onChange((value: string) => {
                this.aiConfig.apiKey = value;
              })
            Text('对话模型')
              .fontSize(10)
              .fontColor(PANEL_MUTED)
              .margin({ top: 12 })
            TextInput({ placeholder: 'gpt-4o-mini', text: this.aiConfig.model })
              .width('100%')
              .height(42)
              .margin({ top: 4 })
              .padding({ left: 11, right: 11 })
              .backgroundColor('#0F000000')
              .borderRadius(9)
              .fontSize(11)
              .fontColor(PANEL_INK)
              .onChange((value: string) => {
                this.aiConfig.model = value;
              })
            TextInput({ placeholder: '语音识别模型，例如 whisper-1', text: this.aiConfig.transcribeModel })
              .width('100%')
              .height(42)
              .margin({ top: 9 })
              .padding({ left: 11, right: 11 })
              .backgroundColor('#0F000000')
              .borderRadius(9)
              .fontSize(11)
              .fontColor(PANEL_INK)
              .onChange((value: string) => {
                this.aiConfig.transcribeModel = value;
              })
            TextInput({ placeholder: '语音合成模型，例如 tts-1', text: this.aiConfig.ttsModel })
              .width('100%')
              .height(42)
              .margin({ top: 9 })
              .padding({ left: 11, right: 11 })
              .backgroundColor('#0F000000')
              .borderRadius(9)
              .fontSize(11)
              .fontColor(PANEL_INK)
              .onChange((value: string) => {
                this.aiConfig.ttsModel = value;
              })
            TextInput({ placeholder: '语音音色，例如 alloy', text: this.aiConfig.ttsVoice })
              .width('100%')
              .height(42)
              .margin({ top: 9 })
              .padding({ left: 11, right: 11 })
              .backgroundColor('#0F000000')
              .borderRadius(9)
              .fontSize(11)
              .fontColor(PANEL_INK)
              .onChange((value: string) => {
                this.aiConfig.ttsVoice = value;
              })
            Row() {
              Text('流式回复')
                .fontSize(12)
                .fontColor(PANEL_INK)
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
                .fontColor(PANEL_INK)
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
              .fontColor(PANEL_MUTED)
              .margin({ top: 16 })
            TextInput({ placeholder: '首席技术官提示词', text: this.aiConfig.systemPrompt })
              .width('100%')
              .height(112)
              .margin({ top: 4 })
              .padding({ left: 11, right: 11, top: 9, bottom: 9 })
              .backgroundColor('#0F000000')
              .borderRadius(9)
              .fontSize(11)
              .fontColor(PANEL_INK)
              .textAlign(TextAlign.Start)
              .onChange((value: string) => {
                this.aiConfig.systemPrompt = value;
              })

            Text('Agent 权限')
              .fontSize(10)
              .fontColor(PANEL_MUTED)
              .margin({ top: 16 })
            Row() {
              Text('工作区')
                .fontSize(12)
                .fontColor(this.aiConfig.permissionMode === 'workspace' ? Color.White : PANEL_INK)
                .backgroundColor(this.aiConfig.permissionMode === 'workspace' ? ACCENT : PANEL_CHIP)
                .borderRadius(9)
                .padding({ left: 18, right: 18, top: 9, bottom: 9 })
                .layoutWeight(1)
                .onClick(() => {
                  this.aiConfig.permissionMode = 'workspace';
                })
              Text('完全访问')
                .fontSize(12)
                .fontColor(this.aiConfig.permissionMode === 'full' ? Color.White : PANEL_INK)
                .backgroundColor(this.aiConfig.permissionMode === 'full' ? ACCENT : PANEL_CHIP)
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
              .fontColor(PANEL_MUTED)
              .lineHeight(15)
              .margin({ top: 7 })

            Text('默认工作区')
              .fontSize(10)
              .fontColor(PANEL_MUTED)
              .margin({ top: 14 })
            TextInput({ placeholder: '/home/duo/smartisan-duo', text: this.aiConfig.workspacePath })
              .width('100%')
              .height(42)
              .margin({ top: 4 })
              .padding({ left: 11, right: 11 })
              .backgroundColor('#0F000000')
              .borderRadius(9)
              .fontSize(11)
              .fontColor(PANEL_INK)
              .onChange((value: string) => {
                this.aiConfig.workspacePath = value;
              })
            Row() {
              Text('选择目录')
                .fontSize(11)
                .fontColor(PANEL_INK)
                .backgroundColor(PANEL_CHIP)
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
                .fontColor(PANEL_INK)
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
              .fontColor(PANEL_MUTED)
              .lineHeight(15)
              .margin({ top: 7 })
            if (this.aiContextPreview.length > 0) {
              Text(this.aiContextPreview)
                .fontSize(9)
                .fontColor(PANEL_MUTED)
                .backgroundColor('#0F000000')
                .borderRadius(8)
                .padding(10)
                .margin({ top: 7 })
                .textAlign(TextAlign.Start)
                .copyOption(CopyOptions.LocalDevice)
            }

            Text('语音链路已内置：按住说话 → 云端转写 → 实时讨论 → 可选语音回复。API Key 只保存在本机 Preferences；对话、工作区上下文、录音及语音回复会发送到所配置的服务。')
              .fontSize(10)
              .fontColor(PANEL_MUTED)
              .lineHeight(16)
              .margin({ top: 16, bottom: 16 })
            Button('保存配置')
              .width('100%')
              .height(40)
              .fontSize(12)
              .fontColor('#FFFFFF')
              .backgroundColor(ACCENT)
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
    .position({ x: this.aiPanelX(), y: 0 })
    .backgroundColor('#2EFFFFFF')
    .backdropBlur(28)
    .border({ width: 1, color: '#73FFFFFF' })
    .shadow({ radius: 28, color: '#66000000', offsetX: -8, offsetY: 0 })
  }

  build() {
    Stack() {
      Image($rawfile(this.wallpaper))
        .width('100%')
        .height('100%')
        .objectFit(ImageFit.Cover)

      if (this.darkOn) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor('#38070A0F')
          .hitTestBehavior(HitTestMode.None)
      }

      Column() {
        if (this.tab === 'workspace') {
          Column() {
            this.desktopView()
          }
          .width('100%')
          .height('100%')
          .transition(r3Rise(14))
        } else if (this.tab === 'apps') {
          Column() {
            this.appsView()
          }
          .width('100%')
          .height('100%')
          .transition(r3Rise(36))
        } else {
          Column() {
            Blank()
            Row() {
              this.tasksView()
            }
            .width('100%')
            .justifyContent(FlexAlign.Center)
            .padding({ top: this.px(this.dockAtTop() ? TNT_DOCK_CELL_H : 0) })
            Blank()
          }
          .width('100%')
          .height('100%')
          .transition(r3Rise(30))
        }
      }
      .width('100%')
      .height('100%')

      if (this.overviewOpen) {
        this.overviewView()
      }

      if (this.tab === 'workspace' || this.tab === 'apps') {
        Column() {
          Blank()
          this.bottomDock()
        }
        .width('100%')
        .height('100%')
        .hitTestBehavior(HitTestMode.Transparent)
      }

      if (this.toast) {
        Text(this.toast)
          .fontSize(12)
          .fontColor(PANEL_INK)
          .padding({ top: 10, bottom: 10, left: 17, right: 17 })
          .borderRadius(12)
          .backgroundColor('#E815181D')
          .border({ width: 1, color: PANEL_LINE })
          .position({ x: this.compact() ? 24 : this.screenWidth / 2 - 110, y: this.screenHeight - 116 })
      }

      if (this.selected !== undefined) {
        Stack() {
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor('#B8090B0F')
            .transition(r3Fade())
            .onClick(() => {
              this.selected = undefined
            })
          Column() {
            this.appDetails(this.selected as DesktopApp)
          }
          .transition(r3Pop())
          .hitTestBehavior(HitTestMode.Default)
        }
        .width('100%')
        .height('100%')
      }

      if (this.searchOpen) {
        Stack() {
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor('#C4090B0F')
            .transition(r3Fade())
            .onClick(() => {
              this.searchOpen = false
              this.dynamicBoardOpen = false
            })
          Column() {
            this.searchPanel()
          }
          .transition(r3Rise(46))
          .hitTestBehavior(HitTestMode.Default)
        }
        .width('100%')
        .height('100%')
      }

      if (this.capsuleVoiceOpen) {
        Stack({ alignContent: Alignment.Center }) {
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor('#99090B0F')
            .transition(r3Fade())
            .onClick(() => this.closeCapsuleVoice())
          Column() {
            this.capsuleVoicePanel()
          }
          .transition(r3Rise(120))
          .hitTestBehavior(HitTestMode.Default)
        }
        .width('100%')
        .height('100%')
      }

      if (this.notesOpen) {
        Stack({ alignContent: Alignment.End }) {
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor('#00000000')
            .transition(r3Fade())
            .onClick(() => {
              this.notesOpen = false
            })
          Column() {
            this.notesPanel()
          }
          .transition(r3SlideX(64))
          .hitTestBehavior(HitTestMode.Default)
        }
        .width('100%')
        .height('100%')
      }

      if (this.wallpaperOpen) {
        Stack() {
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor('#B8090B0F')
            .transition(r3Fade())
            .onClick(() => {
              this.wallpaperOpen = false
            })
          Column() {
            this.wallpaperPanel()
          }
          .transition(r3Rise(120))
          .hitTestBehavior(HitTestMode.Default)
        }
        .width('100%')
        .height('100%')
      }

      if (this.controlOpen) {
        Stack({ alignContent: this.dockAtTop() ? Alignment.TopStart : Alignment.BottomStart }) {
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor('#26000000')
            .transition(r3Fade())
            .onClick(() => {
              this.controlOpen = false
            })
          Column() {
            this.controlPanel()
          }
          .padding({
            left: this.px(18),
            top: this.px(this.dockAtTop() ? TNT_DOCK_CELL_H + 10 : 10),
            bottom: this.px(this.dockAtTop() ? 10 : TNT_DOCK_CELL_H + 16)
          })
          .transition(r3SlideX(-28))
          .hitTestBehavior(HitTestMode.Default)
        }
        .width('100%')
        .height('100%')
      }

      if (this.bangOpen) {
        Stack() {
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor('#C8090B0F')
            .transition(r3Fade())
            .onClick(() => { this.bangOpen = false; })
          Column() {
            Row() {
              Column() {
                Text('大爆炸')
                  .fontSize(18)
                  .fontColor(PANEL_INK)
                  .fontWeight(FontWeight.Medium)
                Text('点按词语复制，随后拖入任意输入框')
                  .fontSize(10)
                  .fontColor(PANEL_MUTED)
                  .margin({ top: 4 })
              }
              .alignItems(HorizontalAlign.Start)
              Blank()
              Button('关闭')
                .fontSize(10)
                .fontColor(PANEL_INK)
                .height(28)
                .backgroundColor('#0F000000')
                .onClick(() => { this.bangOpen = false; })
            }
            .width('100%')
            Text(this.bangSource)
              .fontSize(10)
              .fontColor(PANEL_FAINT)
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .margin({ top: 10, bottom: 12 })
            Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start }) {
              ForEach(this.bangWords, (word: string) => {
                Text(word)
                  .fontSize(13)
                  .fontColor(PANEL_INK)
                  .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                  .margin({ right: 7, bottom: 7 })
                  .borderRadius(9)
                  .backgroundColor('#0F000000')
                  .border({ width: 1, color: PANEL_LINE })
                  .onClick(() => { void this.copyBangWord(word); })
              }, (word: string) => word)
            }
            .width('100%')
          }
          .width(this.compact() ? '90%' : 460)
          .padding(18)
          .borderRadius(20)
          .backgroundColor(GLASS_BG)
          .backdropBlur(24)
          .border({ width: 1, color: '#66FFFFFF' })
          .transition(r3Rise(30))
          .hitTestBehavior(HitTestMode.Default)
        }
        .width('100%')
        .height('100%')
      }

      if (!this.aiPanelMounted && !this.crossDeviceOpen && this.tab !== 'workspace') {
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
        .backgroundColor(this.crossDevice.paired ? '#E8277A4B' : '#E8343A43')
        .border({ width: 1, color: '#24FFFFFF' })
        .shadow({ radius: 14, color: '#55000000', offsetX: -4, offsetY: 0 })
        .position({ x: this.screenWidth - 28, y: this.screenHeight / 2 - 112 })
        .gesture(PanGesture()
          .onActionUpdate((event?: GestureEvent) => {
            if (event && event.offsetX < -30) {
              this.openCrossDevice();
            }
          }))
        .onClick(() => this.openCrossDevice())
      }

      if (this.crossDeviceOpen) {
        Stack({ alignContent: Alignment.End }) {
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor('#88090B0F')
            .transition(r3Fade())
            .onClick(() => { this.crossDeviceOpen = false; })
          Column() {
            this.crossDevicePanel()
          }
          .transition(r3SlideX(64))
          .hitTestBehavior(HitTestMode.Default)
        }
        .width('100%')
        .height('100%')
      }

      if (this.aiPanelMounted) {
        Stack({ alignContent: Alignment.End }) {
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor('#88090B0F')
            .transition(r3Fade())
            .onClick(() => this.closeAi())
          Column() {
            this.aiPanel()
          }
          .transition(r3SlideX(72))
          .hitTestBehavior(HitTestMode.Default)
          .gesture(PanGesture()
            .onActionUpdate((event?: GestureEvent) => {
              if (event && event.offsetX > 56) {
                this.closeAi();
              }
            }))
        }
        .width('100%')
        .height('100%')
      }

      if (this.dockAtTop()) {
        Column() {
          this.topDock()
          Row() {
            Text('一步 · 拖到应用直接打开，放到空白处收进胶囊 · 松手收起')
              .fontSize(10)
              .fontColor('#DCD8D0')
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
              .borderRadius(11)
              .backgroundColor('#B215181D')
              .border({ width: 1, color: PANEL_LINE })
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
          .margin({ top: this.px(10) })
          Blank()
        }
        .width('100%')
        .height('100%')
        .allowDrop([UTD.UniformDataType.PLAIN_TEXT, UTD.UniformDataType.FILE])
        .onDrop((event?: DragEvent) => {
          void this.dropIntoCapsule(event);
        })
        .hitTestBehavior(HitTestMode.Transparent)
      }

      if (this.dockMenuOpen) {
        this.dockContextMenu()
      }

      if (this.appMenuOpen) {
        this.appContextMenu()
      }

      if (this.sysOpen) {
        Stack({ alignContent: Alignment.Center }) {
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor('#61090B0F')
            .transition(r3Fade())
            .onClick(() => this.closeSysTools())
          Column() {
            this.sysWindow()
          }
          .offset({ x: this.sysWinX, y: this.sysWinY })
          .transition(r3Genie())
          .hitTestBehavior(HitTestMode.Default)
        }
        .width('100%')
        .height('100%')
      }

      if (this.smApp !== 'none') {
        Stack({ alignContent: Alignment.Center }) {
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor(Color.Transparent)
            .onClick(() => this.closeSmartisan())
          Column() {
            this.smWindow()
          }
          .offset({ x: this.smWinX, y: this.smWinY })
          .transition(r3Genie())
          .hitTestBehavior(HitTestMode.Default)
        }
        .width('100%')
        .height('100%')
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#181B20')
    .gesture(PanGesture({ fingers: 1, direction: PanDirection.Right, distance: 8 })
      .onActionStart((event: GestureEvent) => {
        const startX = event.fingerList && event.fingerList.length > 0 ? event.fingerList[0].globalX : -1;
        this.leftSwipeStartX = startX;
        this.leftSwipeActive = startX >= 0 && startX < 48 && !this.controlOpen;
        hilog.info(0x0000, 'R3EDGE', 'panStart x=%{public}f active=%{public}d', startX, this.leftSwipeActive ? 1 : 0);
      })
      .onActionUpdate((event: GestureEvent) => {
        if (this.leftSwipeActive && event.offsetX > 60) {
          this.leftSwipeActive = false;
          this.openControlPanel();
        }
      })
      .onActionEnd(() => {
        this.leftSwipeActive = false;
      }))
    .onTouch((event: TouchEvent) => {
      this.handlePadGesture(event);
      this.handleAiEdgeSwipe(event);
    })
    .onMouse((event: MouseEvent) => {
      hilog.info(0x0000, 'R3EDGE', 'mouse action=%{public}d x=%{public}f y=%{public}f',
        event.action as number, event.x, event.y);
      if (event.action === MouseAction.Press && event.x < 48 && !this.controlOpen) {
        this.edgeMouseActive = true;
      } else if (event.action === MouseAction.Move && this.edgeMouseActive && event.x > 100) {
        this.edgeMouseActive = false;
        this.openControlPanel();
      } else if (event.action === MouseAction.Release) {
        this.edgeMouseActive = false;
      }
    })
    .allowDrop([UTD.UniformDataType.PLAIN_TEXT, UTD.UniformDataType.FILE])
    .onDragEnter((event: DragEvent) => {
      this.summonOneStep();
    })
    .onDragLeave((event: DragEvent) => {
      this.closeOneStep();
    })
    .onDrop((event?: DragEvent) => {
      void this.dropIntoCapsule(event);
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
