// SPDX-License-Identifier: Apache-2.0
// AI sidebar / flash capsule living in their own dialog window so they stay
// usable while another task owns the main desktop window. Everything the
// panel needs (config, chat, recording, transcription, notes) runs here
// because the desktop page stops painting while a float window is focused.

import window from '@ohos.window';
import media from '@ohos.multimedia.media';
import abilityAccessCtrl from '@ohos.abilityAccessCtrl';
import fs from '@ohos.file.fs';
import pasteboard from '@ohos.pasteboard';
import common from '@ohos.app.ability.common';
import { BusinessError } from '@ohos.base';
import {
  OverlayService,
  OverlayConfig,
  OverlayMessage,
  OverlayNote,
  overlayMessageId
} from '../services/OverlayService';

const PANEL_BG = '#4DFFFFFF';
const GLASS_EDGE = '#66FFFFFF';
const INK = '#0A0C0F';
const MUTED = '#2A2D33';
const FAINT = '#4A4E55';
const LINE = '#14000000';
const CHIP = '#0D000000';
const BLUE = '#3157C8';
const CAPSULE = '#7189DD';
const ACCENT = '#C92A32';

function bump(key: string): void {
  const current = AppStorage.get<number>(key) ?? 0;
  AppStorage.setOrCreate<number>(key, current + 1);
}

@Entry
@Component
struct FloatPanels {
  // Each float window loads its own page instance; the launcher hands the
  // mode over through AppStorage right before loadContent, which happens
  // sequentially per window.
  @State mode: string = AppStorage.get<string>('ov_window_mode') ?? 'ai';
  @State winName: string = AppStorage.get<string>('ov_window_name') ?? '';
  @State backdropWall: string = AppStorage.get<string>('ov_backdrop_wall') ?? 'tnt-desktop-wallpaper.jpg';
  @State backdropW: number = AppStorage.get<number>('ov_backdrop_sw') ?? 1920;
  @State backdropH: number = AppStorage.get<number>('ov_backdrop_sh') ?? 1080;
  @State backdropX: number = AppStorage.get<number>('ov_backdrop_x') ?? 1504;
  @State backdropY: number = AppStorage.get<number>('ov_backdrop_y') ?? 20;
  @State draft: string = '';
  @State settingsOpen: boolean = false;
  @State messages: OverlayMessage[] = [];
  @State notes: OverlayNote[] = [];
  @State aiBusy: boolean = false;
  @State aiError: string = '';
  @State aiReady: boolean = false;
  @State cfgBase: string = '';
  @State cfgKey: string = '';
  @State cfgModel: string = '';
  @State cfgPrompt: string = '';
  @State cfgTransBase: string = '';
  @State cfgTransModel: string = 'whisper-1';
  @State cfgContext: boolean = false;
  @State cfgError: string = '';
  @State cfgSaved: boolean = false;
  @State recording: boolean = false;
  @State transcribing: boolean = false;
  @State seconds: number = 0;
  @State purpose: string = 'capsule';
  @State transcript: string = '';
  @State micError: string = '';
  @State capsuleCategory: number = 0;
  @State hoveredNoteId: number = -1;
  @State playingNoteId: number = -1;

  private ctx?: common.UIAbilityContext;
  private config: OverlayConfig = OverlayService.defaultConfig();
  private recorder?: media.AudioRecorder;
  private notePlayer?: media.AudioPlayer;
  private recordPath: string = '';
  private timer: number = -1;

  aboutToAppear(): void {
    try {
      this.ctx = getContext(this) as common.UIAbilityContext;
    } catch (error) {
      return;
    }
    const context = this.ctx;
    OverlayService.loadConfig(context).then((cfg: OverlayConfig) => {
      this.config = cfg;
      this.cfgBase = cfg.baseUrl;
      this.cfgKey = cfg.apiKey;
      this.cfgModel = cfg.model;
      this.cfgPrompt = cfg.systemPrompt;
      this.cfgTransBase = cfg.transcribeBase;
      this.cfgTransModel = cfg.transcribeModel;
      this.cfgContext = cfg.contextEnabled;
      this.aiReady = cfg.baseUrl.length > 0 && cfg.apiKey.length > 0;
    }).catch((error: BusinessError) => {
    });
    this.notes = OverlayService.loadNotes(context);
    const shared = AppStorage.get<OverlayMessage[]>('ov_ai_messages');
    if (shared !== undefined && shared.length > 0) {
      this.messages = shared.slice();
    }
  }

  aboutToDisappear(): void {
    this.releaseRecorder();
    this.stopNotePlayer();
  }

  private timerLabel(): string {
    const mm = Math.floor(this.seconds / 60);
    const ss = this.seconds % 60;
    return `${mm < 10 ? '0' : ''}${mm}:${ss < 10 ? '0' : ''}${ss}`;
  }

  private stageLabel(): string {
    if (this.transcribing) {
      return '正在转写…';
    }
    if (this.recording) {
      return '正在录音 · 再次点击结束';
    }
    return '点击开始录音，结束后自动生成胶囊';
  }

  private closeSelf(closeKey: string): void {
    bump(closeKey);
    if (this.winName.length === 0) {
      return;
    }
    try {
      window.findWindow(this.winName).destroyWindow().catch(() => {
      });
    } catch (error) {
    }
  }

  private releaseRecorder(): void {
    if (this.timer >= 0) {
      clearInterval(this.timer);
      this.timer = -1;
    }
    const recorder = this.recorder;
    this.recorder = undefined;
    if (recorder !== undefined) {
      try {
        recorder.release();
      } catch (error) {
      }
    }
    this.recording = false;
  }

  private removeFile(path: string): void {
    if (path.length === 0) {
      return;
    }
    try {
      fs.unlinkSync(path);
    } catch (error) {
    }
  }

  @Builder
  private header(title: string, closeKey: string) {
    Row() {
      Text(title)
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor(INK)
      Blank()
      if (this.mode === 'capsule') {
        Text('队列')
          .fontSize(11)
          .fontColor(MUTED)
          .padding({ left: 9, right: 9, top: 5, bottom: 5 })
          .borderRadius(9)
          .backgroundColor(CHIP)
          .margin({ right: 6 })
          .onClick(() => {
            AppStorage.setOrCreate<boolean>('ov_notes_pending', true);
            this.closeSelf(closeKey);
          })
      }
      if (this.mode !== 'capsule') {
        Text('设')
          .fontSize(11)
          .fontColor(MUTED)
          .width(30)
          .height(30)
          .textAlign(TextAlign.Center)
          .borderRadius(15)
          .backgroundColor(this.settingsOpen ? CHIP : '#00000000')
          .margin({ right: 4 })
          .onClick(() => { this.settingsOpen = !this.settingsOpen; })
      }
      Text('×')
        .fontSize(20)
        .fontColor(MUTED)
        .width(30)
        .height(30)
        .textAlign(TextAlign.Center)
        .borderRadius(15)
        .onClick(() => this.closeSelf(closeKey))
    }
    .width('100%')
    .height(44)
  }

  @Builder
  private fieldLabel(text: string) {
    Text(text)
      .fontSize(10)
      .fontColor(MUTED)
      .width('100%')
      .margin({ top: 8, bottom: 4 })
  }

  @Builder
  private settingsPanel() {
    Column() {
      this.header('AI 设置', 'ov_ai_close_tick')

      Scroll() {
        Column() {
          this.fieldLabel('API 地址')
          TextInput({ text: this.cfgBase, placeholder: 'https://api.openai.com/v1' })
            .height(38)
            .fontSize(11)
            .fontColor(INK)
            .placeholderColor(FAINT)
            .backgroundColor('#B3FFFFFF')
            .borderRadius(10)
            .border({ width: 1, color: LINE })
            .onChange((value: string) => { this.cfgBase = value; })
          this.fieldLabel('API Key（仅保存在本机）')
          TextInput({ text: this.cfgKey, placeholder: 'sk-…' })
            .type(InputType.Password)
            .height(38)
            .fontSize(11)
            .fontColor(INK)
            .placeholderColor(FAINT)
            .backgroundColor('#B3FFFFFF')
            .borderRadius(10)
            .border({ width: 1, color: LINE })
            .onChange((value: string) => { this.cfgKey = value; })
          this.fieldLabel('模型')
          TextInput({ text: this.cfgModel, placeholder: 'gpt-4o-mini' })
            .height(38)
            .fontSize(11)
            .fontColor(INK)
            .placeholderColor(FAINT)
            .backgroundColor('#B3FFFFFF')
            .borderRadius(10)
            .border({ width: 1, color: LINE })
            .onChange((value: string) => { this.cfgModel = value; })
          this.fieldLabel('System Prompt')
          TextArea({ text: this.cfgPrompt, placeholder: '留空使用默认提示词' })
            .height(88)
            .fontSize(11)
            .fontColor(INK)
            .placeholderColor(FAINT)
            .backgroundColor('#B3FFFFFF')
            .borderRadius(10)
            .border({ width: 1, color: LINE })
            .onChange((value: string) => { this.cfgPrompt = value; })

          this.fieldLabel('本地转写服务（如 http://127.0.0.1:8000/v1）')
          TextInput({ text: this.cfgTransBase, placeholder: '留空则使用上面的 API 地址转写' })
            .height(38)
            .fontSize(11)
            .fontColor(INK)
            .placeholderColor(FAINT)
            .backgroundColor('#B3FFFFFF')
            .borderRadius(10)
            .border({ width: 1, color: LINE })
            .onChange((value: string) => { this.cfgTransBase = value; })
          this.fieldLabel('转写模型')
          TextInput({ text: this.cfgTransModel, placeholder: 'whisper-1' })
            .height(38)
            .fontSize(11)
            .fontColor(INK)
            .placeholderColor(FAINT)
            .backgroundColor('#B3FFFFFF')
            .borderRadius(10)
            .border({ width: 1, color: LINE })
            .onChange((value: string) => { this.cfgTransModel = value; })

          Row() {
            Text('附带项目上下文')
              .fontSize(11)
              .fontColor(INK)
            Blank()
            Toggle({ type: ToggleType.Switch, isOn: this.cfgContext })
              .onChange((on: boolean) => { this.cfgContext = on; })
          }
          .width('100%')
          .margin({ top: 12 })

          if (this.cfgError.length > 0) {
            Text(this.cfgError)
              .fontSize(10)
              .fontColor(ACCENT)
              .width('100%')
              .margin({ top: 8 })
          } else if (this.cfgSaved) {
            Text('已保存')
              .fontSize(10)
              .fontColor(BLUE)
              .width('100%')
              .margin({ top: 8 })
          }

          Text('保存')
            .fontSize(12)
            .fontColor('#FFFFFF')
            .width('100%')
            .height(40)
            .textAlign(TextAlign.Center)
            .borderRadius(12)
            .backgroundColor(BLUE)
            .margin({ top: 14, bottom: 4 })
            .onClick(() => this.saveSettings())
        }
        .padding({ bottom: 20 })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Auto)
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16, top: 6, bottom: 14 })
  }

  @Builder
  private aiBubble(message: OverlayMessage) {
    Column() {
      Text(message.role === 'user' ? '我' : 'AI')
        .fontSize(9)
        .fontColor(message.role === 'user' ? MUTED : BLUE)
        .margin({ bottom: 3 })
      Text(message.content.length > 0 ? message.content : (this.aiBusy ? '…' : ''))
        .fontSize(12)
        .lineHeight(19)
        .fontColor(INK)
        .width('100%')
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(12)
    .margin({ bottom: 8 })
    .borderRadius(14)
    .backgroundColor(message.role === 'user' ? '#0D3157C8' : '#B3FFFFFF')
    .border({ width: 1, color: LINE })
    .alignSelf(message.role === 'user' ? ItemAlign.End : ItemAlign.Start)
  }

  @Builder
  private aiPanel() {
    Column() {
      this.header('AI 助手', 'ov_ai_close_tick')

      if (!this.aiReady) {
        Column() {
          Text('尚未配置 AI')
            .fontSize(13)
            .fontColor(INK)
          Text('点右上角「设」填写 API Key，保存后即可在这里对话。')
            .fontSize(11)
            .fontColor(MUTED)
            .lineHeight(17)
            .margin({ top: 6 })
        }
        .width('100%')
        .padding(14)
        .borderRadius(14)
        .backgroundColor(CHIP)
      }

      List({ space: 0 }) {
        ForEach(this.messages, (message: OverlayMessage) => {
          ListItem() {
            this.aiBubble(message)
          }
        }, (message: OverlayMessage) => `${message.id}`)
      }
      .layoutWeight(1)
      .width('100%')
      .margin({ top: 8, bottom: 8 })
      .scrollBar(BarState.Auto)

      if (this.aiError.length > 0) {
        Text(this.aiError)
          .fontSize(10)
          .fontColor(ACCENT)
          .width('100%')
          .margin({ bottom: 6 })
      }

      Row({ space: 8 }) {
        TextInput({ placeholder: this.aiBusy ? 'AI 正在回复…' : '问点什么', text: this.draft })
          .layoutWeight(1)
          .height(40)
          .fontSize(12)
          .fontColor(INK)
          .placeholderColor(FAINT)
          .backgroundColor('#B3FFFFFF')
          .borderRadius(12)
          .border({ width: 1, color: LINE })
          .onChange((value: string) => { this.draft = value; })
          .onSubmit(() => this.send())
        Text(this.recording && this.purpose === 'voice' ? '停' : (this.transcribing ? '…' : '麦'))
          .fontSize(12)
          .fontColor(this.recording && this.purpose === 'voice' ? '#FFFFFF' : BLUE)
          .width(40)
          .height(40)
          .textAlign(TextAlign.Center)
          .borderRadius(12)
          .backgroundColor(this.recording && this.purpose === 'voice' ? BLUE : '#B3FFFFFF')
          .border({ width: 1, color: LINE })
          .onClick(() => this.toggleVoiceInput())
        Text('↑')
          .fontSize(16)
          .fontColor('#FFFFFF')
          .width(40)
          .height(40)
          .textAlign(TextAlign.Center)
          .borderRadius(12)
          .backgroundColor(BLUE)
          .onClick(() => this.send())
      }
      .width('100%')

      if (this.micError.length > 0) {
        Text(this.micError)
          .fontSize(10)
          .fontColor(ACCENT)
          .width('100%')
          .margin({ top: 6 })
      }
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16, top: 6, bottom: 14 })
  }

  private saveSettings(): void {
    const context = this.ctx;
    if (context === undefined) {
      this.cfgError = '保存失败：窗口上下文不可用';
      return;
    }
    const cfg: OverlayConfig = {
      baseUrl: this.cfgBase.trim().replace(/\/+$/, ''),
      apiKey: this.cfgKey.trim(),
      model: this.cfgModel.trim() || 'gpt-4o-mini',
      systemPrompt: this.cfgPrompt,
      transcribeBase: this.cfgTransBase.trim().replace(/\/+$/, ''),
      transcribeModel: this.cfgTransModel.trim() || 'whisper-1',
      contextEnabled: this.cfgContext
    };
    this.cfgError = '';
    this.cfgSaved = false;
    OverlayService.saveConfig(context, cfg).then(() => {
      this.config = cfg;
      this.cfgSaved = true;
      this.aiReady = cfg.baseUrl.length > 0 && cfg.apiKey.length > 0;
      bump('ov_cfg_changed_tick');
    }).catch((error: BusinessError) => {
      this.cfgError = `保存失败：${error.message || '未知错误'}`;
    });
  }

  private send(): void {
    const text = this.draft.trim();
    if (text.length === 0 || this.aiBusy) {
      return;
    }
    this.draft = '';
    this.aiError = '';
    const history = this.messages.slice();
    const userMessage: OverlayMessage = { id: overlayMessageId(), role: 'user', content: text };
    this.messages = this.messages.concat([userMessage]);
    this.aiBusy = true;
    OverlayService.chat(this.config, history, text).then((result) => {
      this.aiBusy = false;
      if (result.error.length > 0) {
        this.aiError = result.error;
      } else {
        const reply: OverlayMessage = { id: overlayMessageId(), role: 'assistant', content: result.reply };
        this.messages = this.messages.concat([reply]);
      }
      AppStorage.setOrCreate<OverlayMessage[]>('ov_ai_messages', this.messages.slice(-60));
    });
  }

  private toggleVoiceInput(): void {
    if (this.recording && this.purpose === 'voice') {
      this.stopRecording();
      return;
    }
    if (this.transcribing) {
      return;
    }
    this.micError = '';
    this.startRecording('voice');
  }

  private async startRecording(purpose: string): Promise<void> {
    const context = this.ctx;
    if (context === undefined || this.recording || this.transcribing) {
      return;
    }
    try {
      const result = await abilityAccessCtrl.createAtManager().requestPermissionsFromUser(
        context,
        ['ohos.permission.MICROPHONE']
      );
      const granted = result.authResults.length > 0 && result.authResults[0] === 0;
      if (!granted) {
        this.micError = '麦克风权限未开启，请在系统设置中允许桌面使用麦克风';
        return;
      }
      const path = `${context.filesDir}/${purpose === 'capsule' ? 'flash_capsule' : 'flash_voice'}_${Date.now()}.m4a`;
      const recorder = media.createAudioRecorder();
      recorder.prepare({
        uri: `file://${path}`,
        audioEncoderMime: media.CodecMimeType.AUDIO_AAC,
        fileFormat: media.ContainerFormatType.CFT_MPEG_4A
      });
      recorder.start();
      this.recorder = recorder;
      this.recordPath = path;
      this.purpose = purpose;
      this.recording = true;
      this.seconds = 0;
      this.transcript = '';
      this.micError = '';
      if (this.timer >= 0) {
        clearInterval(this.timer);
      }
      this.timer = setInterval(() => {
        this.seconds += 1;
        if (this.seconds >= 120) {
          this.stopRecording();
        }
      }, 1000);
    } catch (error) {
      this.recording = false;
      this.micError = `无法开始录音：${(error as BusinessError).message || '未知错误'}`;
      const recorder = this.recorder;
      this.recorder = undefined;
      if (recorder !== undefined) {
        try {
          recorder.release();
        } catch (releaseError) {
        }
      }
      this.removeFile(this.recordPath);
      this.recordPath = '';
    }
  }

  private stopRecording(): void {
    if (this.timer >= 0) {
      clearInterval(this.timer);
      this.timer = -1;
    }
    const recorder = this.recorder;
    const path = this.recordPath;
    const purpose = this.purpose;
    const seconds = this.seconds;
    this.recorder = undefined;
    this.recordPath = '';
    this.recording = false;
    if (recorder === undefined || path.length === 0) {
      return;
    }
    try {
      recorder.stop();
    } catch (error) {
      this.micError = `录音结束失败：${(error as BusinessError).message || '未知错误'}`;
      this.removeFile(path);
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
    this.transcribing = true;
    this.finishTranscription(path, purpose, seconds);
  }

  private async finishTranscription(path: string, purpose: string, seconds: number): Promise<void> {
    const context = this.ctx;
    if (context === undefined) {
      this.transcribing = false;
      return;
    }
    const hasService = this.config.transcribeBase.trim().length > 0 || this.config.baseUrl.trim().length > 0;
    let text = '';
    let reason = '';
    if (!hasService) {
      reason = '未配置语音转写服务，录音已存入胶囊；在设置里填写本地转写服务或 API 后可自动转写';
    } else {
      try {
        text = await OverlayService.transcribe(this.config, path);
      } catch (error) {
        reason = `语音转写失败（${(error as BusinessError).message || '网络错误'}）`;
      }
    }
    this.transcribing = false;
    if (text.length > 0) {
      this.transcript = text;
      OverlayService.addNoteWithAudio(context, text, path, this.capsuleCategory);
      this.recordPath = path;
      this.seconds = 0;
      this.notes = OverlayService.loadNotes(context);
      AppStorage.setOrCreate<OverlayNote[]>('duo_quick_notes', this.notes);
      bump('ov_notes_changed_tick');
      this.micError = '';
      if (purpose === 'voice') {
        this.draft = text;
      }
      return;
    }
    if (purpose === 'capsule') {
      const fallback = `语音胶囊 · 录制 ${seconds} 秒（未转写）`;
      OverlayService.addNoteWithAudio(context, fallback, path, this.capsuleCategory);
      this.recordPath = path;
      this.notes = OverlayService.loadNotes(context);
      AppStorage.setOrCreate<OverlayNote[]>('duo_quick_notes', this.notes);
      bump('ov_notes_changed_tick');
      this.micError = reason.length > 0 ? `${reason}，录音已存入胶囊` : '没有识别到语音内容，录音已存入胶囊';
      return;
    }
    this.micError = reason.length > 0 ? `${reason}，录音已存入胶囊` : '没有识别到语音内容';
    this.removeFile(path);
  }

  private categoryFill(index: number): string {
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

  private categoryDot(index: number): string {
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

  private categoryName(index: number): string {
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

  private captureFill(): string {
    return '#CC' + this.categoryFill(this.capsuleCategory).substring(1);
  }

  private cardFill(index: number, done: boolean): string {
    return (done ? '#66' : '#F2') + this.categoryFill(index).substring(1);
  }

  private waveHeight(index: number, seed: number): number {
    return 4 + ((index * 5 + seed * 3) % 7) * 2;
  }

  private noteTimeLabel(time: string): string {
    if (time.length < 16) {
      return time;
    }
    return `${time.substring(5, 10).replace('-', '/')} ${time.substring(11, 16)}`;
  }

  private discardCapsuleDraft(): void {
    if (this.recording) {
      if (this.timer >= 0) {
        clearInterval(this.timer);
        this.timer = -1;
      }
      const recorder = this.recorder;
      this.recorder = undefined;
      this.recording = false;
      if (recorder !== undefined) {
        try {
          recorder.stop();
          recorder.release();
        } catch (error) {
        }
      }
    }
    this.removeFile(this.recordPath);
    this.recordPath = '';
    this.transcript = '';
    this.seconds = 0;
    this.micError = '';
  }

  private playDraft(): void {
    if (this.recording || this.recordPath.length === 0) {
      return;
    }
    this.stopNotePlayer();
    const player = media.createAudioPlayer();
    this.notePlayer = player;
    this.playingNoteId = 0;
    player.on('finish', () => {
      if (this.notePlayer === player) {
        this.stopNotePlayer();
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
    player.src = `file://${this.recordPath}`;
  }

  private stopNotePlayer(): void {
    const player = this.notePlayer;
    this.notePlayer = undefined;
    this.playingNoteId = -1;
    if (player !== undefined) {
      try {
        player.release();
      } catch (error) {
      }
    }
  }

  private playNoteAudio(note: OverlayNote): void {
    if (note.audio.length === 0) {
      this.micError = '这条胶囊没有录音';
      return;
    }
    if (this.playingNoteId === note.id) {
      this.stopNotePlayer();
      return;
    }
    this.stopNotePlayer();
    const player = media.createAudioPlayer();
    this.notePlayer = player;
    this.playingNoteId = note.id;
    player.on('finish', () => {
      if (this.notePlayer === player) {
        this.stopNotePlayer();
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
    player.src = `file://${note.audio}`;
  }

  private copyCapsuleText(text: string): void {
    const trimmed = text.trim();
    if (trimmed.length === 0) {
      return;
    }
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, trimmed);
      pasteboard.getSystemPasteboard().setData(data).then(() => {
        this.micError = '文字已复制';
      }).catch((error: BusinessError) => {
        this.micError = '复制失败';
      });
    } catch (error) {
      this.micError = '复制失败';
    }
  }

  private requestBigBang(text: string): void {
    if (text.trim().length === 0) {
      return;
    }
    AppStorage.setOrCreate<string>('ov_bang_text', text.trim());
    bump('ov_bang_tick');
  }

  private replaceNotes(notes: OverlayNote[]): void {
    const context = this.ctx;
    if (context === undefined) {
      return;
    }
    OverlayService.saveNotes(context, notes);
    this.notes = OverlayService.loadNotes(context);
    AppStorage.setOrCreate<OverlayNote[]>('duo_quick_notes', this.notes);
    bump('ov_notes_changed_tick');
  }

  private deleteNote(note: OverlayNote): void {
    const remaining: OverlayNote[] = [];
    for (const item of this.notes) {
      if (item.id !== note.id) {
        remaining.push(item);
      }
    }
    this.replaceNotes(remaining);
  }

  private toggleNoteDone(note: OverlayNote): void {
    const updated: OverlayNote[] = [];
    for (const item of this.notes) {
      if (item.id === note.id) {
        item.done = !item.done;
      }
      updated.push(item);
    }
    this.replaceNotes(updated);
  }

  @Builder
  private capsuleIcon(kind: string, tint: string, size: number = 16) {
    Stack() {
      if (kind === 'trash') {
        Column()
          .width(size * 0.5)
          .height(size * 0.6)
          .border({ width: 1.2, color: tint })
          .borderRadius(2)
          .offset({ y: size * 0.13 })
        Column()
          .width(size * 0.72)
          .height(1.2)
          .backgroundColor(tint)
          .offset({ y: -size * 0.27 })
      } else if (kind === 'boom') {
        Column()
          .width(size * 0.9)
          .height(1.4)
          .backgroundColor(tint)
          .rotate({ angle: 45 })
        Column()
          .width(size * 0.9)
          .height(1.4)
          .backgroundColor(tint)
          .rotate({ angle: -45 })
        Column()
          .width(size * 0.9)
          .height(1.4)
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
          .width(size * 0.56)
          .height(size * 0.7)
          .border({ width: 1.2, color: tint })
          .borderRadius(2)
          .offset({ x: size * 0.1, y: size * 0.1 })
        Column()
          .width(size * 0.56)
          .height(size * 0.7)
          .border({ width: 1.2, color: tint })
          .borderRadius(2)
          .offset({ x: -size * 0.1, y: -size * 0.1 })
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
        .fill(this.categoryDot(slot))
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
  private capsuleDotsRow(category: number, size: number, selected: boolean) {
    Row({ space: size > 8 ? 6 : 4 }) {
      ForEach([0, 1, 2, 3, 4], (slot: number) => {
        this.categoryBadge(slot, slot === category ? size + 3 : size)
      }, (slot: number) => `badge-${category}-${slot}-${selected}`)
    }
  }

  @Builder
  private capsuleCard(note: OverlayNote) {
    Column() {
      Row() {
        this.capsuleDotsRow(note.category, 15, false)
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
      .offset({ y: -21 })
      .zIndex(2)
      Text(note.text)
        .fontSize(12)
        .lineHeight(18)
        .fontColor('#FFFFFF')
        .maxLines(3)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
        .margin({ top: 0 })
      Row() {
        Row() {
          ForEach([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17], (bar: number) => {
            Column()
              .width(2)
              .height(this.waveHeight(bar, note.id % 5))
              .borderRadius(1)
              .backgroundColor('#73FFFFFF')
          }, (bar: number) => `nw-${note.id}-${bar}`)
        }
        .layoutWeight(1)
        .justifyContent(FlexAlign.SpaceBetween)
        .alignItems(VerticalAlign.Center)
        Text(this.noteTimeLabel(note.time))
          .fontSize(9)
          .fontColor('#A6FFFFFF')
          .margin({ left: 8 })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .margin({ top: 8 })
      Row() {
        Column() {
          this.capsuleIcon('trash', '#FFFFFF')
        }
        .layoutWeight(1)
        .height(30)
        .justifyContent(FlexAlign.Center)
        .onClick(() => {
          if (this.hoveredNoteId === note.id) {
            this.deleteNote(note);
          }
        })
        Column()
          .width(1)
          .height(14)
          .backgroundColor('#33FFFFFF')
        Column() {
          this.capsuleIcon('boom', '#FFFFFF')
        }
        .layoutWeight(1)
        .height(30)
        .justifyContent(FlexAlign.Center)
        .onClick(() => {
          if (this.hoveredNoteId === note.id) {
            this.requestBigBang(note.text);
          }
        })
        Column()
          .width(1)
          .height(14)
          .backgroundColor('#33FFFFFF')
        Column() {
          this.capsuleIcon(this.playingNoteId === note.id ? 'check' : 'play', '#FFFFFF')
        }
        .layoutWeight(1)
        .height(30)
        .justifyContent(FlexAlign.Center)
        .opacity(note.audio.length > 0 ? 1 : 0.35)
        .onClick(() => {
          if (this.hoveredNoteId === note.id) {
            this.playNoteAudio(note);
          }
        })
        Column()
          .width(1)
          .height(14)
          .backgroundColor('#33FFFFFF')
        Column() {
          this.capsuleIcon('check', '#FFFFFF')
        }
        .layoutWeight(1)
        .height(30)
        .justifyContent(FlexAlign.Center)
        .onClick(() => {
          if (this.hoveredNoteId === note.id) {
            this.toggleNoteDone(note);
          }
        })
      }
      .width('100%')
      .margin({ top: 4 })
      .opacity(this.hoveredNoteId === note.id || note.done || this.playingNoteId === note.id ? 0.95 : 0)
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 14, bottom: 10 })
    .margin({ bottom: 10 })
    .borderRadius(24)
    .backgroundColor(this.cardFill(note.category, note.done))
    .backdropBlur(14)
    .border({ width: 1, color: '#40FFFFFF' })
    .shadow({ radius: 12, color: '#26000000', offsetX: 0, offsetY: 3 })
    .opacity(note.done ? 0.62 : 1)
    .onHover((isHover: boolean) => {
      this.hoveredNoteId = isHover ? note.id : -1;
    })
  }

  @Builder
  private capsulePanel() {
    Column() {
      this.header('闪念胶囊', 'ov_cap_close_tick')

      Column() {
        this.capsuleDotsRow(this.capsuleCategory, 16, true)
      }
      .margin({ top: 2, bottom: -6 })
      .zIndex(2)

      Column() {
        Blank()
        Text(this.recording ? this.timerLabel() : (this.transcribing ? '正在转写…' :
          (this.transcript.length > 0 ? '已生成胶囊' : '轻触说话，记下这一闪念')))
          .fontSize(this.recording ? 20 : 13)
          .fontWeight(FontWeight.Medium)
          .fontColor('#FFFFFF')
        if (!this.recording) {
          Text(this.stageLabel())
            .fontSize(9)
            .fontColor('#BFFFFFFF')
            .margin({ top: 3 })
        }
        Row({ space: 20 }) {
          Column() {
            this.capsuleIcon('trash', '#FFFFFF')
          }
          .width(30)
          .height(30)
          .justifyContent(FlexAlign.Center)
          .opacity(this.recording || this.transcript.length > 0 ? 0.92 : 0.55)
          .onClick(() => this.discardCapsuleDraft())
          Column() {
            this.capsuleIcon('boom', '#FFFFFF')
          }
          .width(30)
          .height(30)
          .justifyContent(FlexAlign.Center)
          .opacity(this.transcript.length > 0 ? 0.92 : 0.55)
          .onClick(() => this.requestBigBang(this.transcript))
          Column() {
            this.capsuleIcon('play', '#FFFFFF')
          }
          .width(30)
          .height(30)
          .justifyContent(FlexAlign.Center)
          .opacity(this.recordPath.length > 0 && !this.recording ? 0.92 : 0.55)
          .onClick(() => this.playDraft())
          Column() {
            this.capsuleIcon('copy', '#FFFFFF')
          }
          .width(30)
          .height(30)
          .justifyContent(FlexAlign.Center)
          .opacity(this.transcript.length > 0 ? 0.92 : 0.55)
          .onClick(() => this.copyCapsuleText(this.transcript))
        }
        .margin({ top: 7 })
        Row() {
          ForEach([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27], (bar: number) => {
            Column()
              .width(3)
              .height(this.waveHeight(bar, this.recording ? this.seconds : 2))
              .borderRadius(2)
              .backgroundColor('#66FFFFFF')
          }, (bar: number) => `cw-${bar}`)
        }
        .width('100%')
        .justifyContent(FlexAlign.SpaceBetween)
        .margin({ top: 6, bottom: 9 })
      }
      .width('100%')
      .height(112)
      .padding({ left: 18, right: 18 })
      .justifyContent(FlexAlign.Center)
      .borderRadius(56)
      .backgroundColor(this.captureFill())
      .backdropBlur(18)
      .border({ width: 1, color: '#59FFFFFF' })
      .shadow({ radius: 18, color: '#33000000', offsetX: 0, offsetY: 6 })
      .onClick(() => this.toggleCapsuleRecording())

      Row({ space: 16 }) {
        ForEach([0, 1, 2, 3, 4], (slot: number) => {
          Column({ space: 4 }) {
            Stack() {
              this.categoryBadge(slot, this.capsuleCategory === slot ? 24 : 20)
            }
            .width(26)
            .height(26)
            Text(this.categoryName(slot))
              .fontSize(9)
              .fontColor(this.capsuleCategory === slot ? INK : MUTED)
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Center)
          .onClick(() => {
            this.capsuleCategory = slot;
          })
        }, (slot: number) => `cat-${slot}`)
      }
      .width('100%')
      .padding({ top: 10, bottom: 2 })

      if (this.micError.length > 0) {
        Text(this.micError)
          .fontSize(9)
          .fontColor(ACCENT)
          .width('100%')
          .maxLines(2)
          .margin({ bottom: 6 })
      }

      Row() {
        Text('胶囊队列')
          .fontSize(11)
          .fontColor(MUTED)
        Blank()
        Text(`${this.notes.length} 条`)
          .fontSize(9)
          .fontColor(FAINT)
      }
      .width('100%')
      .margin({ top: 8, bottom: 6 })

      List() {
        ForEach(this.notes, (note: OverlayNote) => {
          ListItem() {
            this.capsuleCard(note)
          }
        }, (note: OverlayNote) => `${note.id}-${note.done}-${note.category}`)
      }
      .layoutWeight(1)
      .width('100%')
      .scrollBar(BarState.Auto)
    }
    .width('100%')
    .height('100%')
    .padding({ left: 14, right: 14, top: 6, bottom: 12 })
  }

  private toggleCapsuleRecording(): void {
    if (this.recording) {
      this.stopRecording();
      return;
    }
    if (this.transcribing) {
      return;
    }
    this.micError = '';
    this.startRecording('capsule');
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Image($rawfile('glass/' + this.backdropWall))
        .width(this.backdropW)
        .height(this.backdropH)
        .objectFit(ImageFit.Cover)
        .position({ x: -this.backdropX, y: -this.backdropY })
        .hitTestBehavior(HitTestMode.None)
      Column() {
        if (this.mode === 'capsule') {
          this.capsulePanel()
        } else if (this.settingsOpen) {
          this.settingsPanel()
        } else {
          this.aiPanel()
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor(PANEL_BG)
      .borderRadius({ topLeft: 22, bottomLeft: 22, topRight: 22, bottomRight: 22 })
      .border({ width: 1, color: GLASS_EDGE })
      .shadow({ radius: 26, color: '#59000000', offsetX: 0, offsetY: 6 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#00000000')
  }
}