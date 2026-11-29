// SPDX-License-Identifier: Apache-2.0
import app from '@system.app';
import display from '@ohos.display';
import { KeyCode } from '@ohos.multimodalInput.keyCode';
import { BusinessError } from '@ohos.base';
import {
  AppItemInfo,
  CommonConstants,
  launcherAbilityManager,
  ResourceManager,
  windowManager
} from '@ohos/common';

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

interface QuickNote {
  id: number;
  text: string;
  createdAt: string;
}

const DEFAULT_PINS = [
  'com.ohos.settings',
  'com.ohos.notes',
  'com.ohos.photos'
];

const INK = '#F5F2EC';
const MUTED = '#B9B5AE';
const FAINT = '#87857F';
const ACCENT = '#C92A32';
const PANEL = '#25282BD9';
const PANEL_DARK = '#191C20D9';
const LINE = '#FFFFFF16';

@Entry
@Component
struct EntryView {
  @State apps: DesktopApp[] = [];
  @State icons: Record<string, string> = {};
  @State pins: string[] = [];
  @State tab: DesktopTab = 'workspace';
  @State query: string = '';
  @State selected: DesktopApp | undefined = undefined;
  @State searchOpen: boolean = false;
  @State notesOpen: boolean = false;
  @State notes: QuickNote[] = [];
  @State noteDraft: string = '';
  @State screenWidth: number = 1280;
  @State screenHeight: number = 720;
  @State clock: string = '';
  @State date: string = '';
  @State loadError: string = '';
  @State toast: string = '';
  private timer: number = -1;
  private toastTimer: number = -1;
  private readonly resourceManager = ResourceManager.getInstance();

  get compact(): boolean {
    return this.screenWidth < 1000;
  }

  get appColumns(): number {
    return this.compact ? 3 : 5;
  }

  get appGridHeight(): number {
    return Math.max(128, Math.ceil(this.filteredApps.length / this.appColumns) * 132);
  }

  get searchGridHeight(): number {
    return Math.max(128, Math.ceil(this.filteredApps.length / (this.compact ? 3 : 5)) * 126);
  }

  get filteredApps(): DesktopApp[] {
    const keyword = this.query.trim().toLocaleLowerCase();
    if (!keyword) {
      return this.apps;
    }
    return this.apps.filter((item) =>
      item.name.toLocaleLowerCase().includes(keyword) ||
      item.bundleName.toLocaleLowerCase().includes(keyword)
    );
  }

  get pinnedApps(): DesktopApp[] {
    return this.pins
      .map((bundleName) => this.apps.find((item) => item.bundleName === bundleName))
      .filter((item): item is DesktopApp => item !== undefined);
  }

  aboutToAppear(): void {
    this.updateDisplay();
    this.updateClock();
    this.timer = setInterval(() => this.updateClock(), 1000);
    const savedPins = AppStorage.get<string[]>('duo_desktop_pins');
    this.pins = savedPins ? savedPins : DEFAULT_PINS;
    const savedNotes = AppStorage.get<QuickNote[]>('duo_quick_notes');
    this.notes = savedNotes ? savedNotes : [];
    this.loadApps();
    app.setImageRawDataCacheSize(20000000);
    app.setImageCacheCount(100);
  }

  aboutToDisappear(): void {
    if (this.timer >= 0) {
      clearInterval(this.timer);
      this.timer = -1;
    }
    if (this.toastTimer >= 0) {
      clearTimeout(this.toastTimer);
    }
  }

  private updateDisplay(): void {
    try {
      const currentDisplay = display.getDefaultDisplaySync();
      this.screenWidth = px2vp(currentDisplay.width);
      this.screenHeight = px2vp(currentDisplay.height);
    } catch (error) {
      this.screenWidth = px2vp(windowManager.getWindowWidth());
      this.screenHeight = px2vp(windowManager.getWindowHeight());
    }
  }

  private updateClock(): void {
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
      const items: AppItemInfo[] = await launcherAbilityManager.getLauncherAbilityList();
      const seen = new Set<string>();
      const loaded: DesktopApp[] = [];
      for (const item of items) {
        if (!item.bundleName || !item.abilityName || !item.moduleName) {
          continue;
        }
        if (item.bundleName === CommonConstants.LAUNCHER_BUNDLE) {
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
          name: item.appName || item.bundleName.split('.').pop() || item.bundleName,
          system: item.isSystemApp === true,
          iconId: item.appIconId || 0
        });
      }
      this.apps = loaded.sort((a, b) => a.name.localeCompare(b.name, 'zh-CN'));
      this.loadIcons();
    } catch (error) {
      this.loadError = `应用列表加载失败：${(error as BusinessError).message || '未知错误'}`;
    }
  }

  private loadIcons(): void {
    for (const item of this.apps) {
      this.resourceManager.getAppIconWithCache(
        item.iconId,
        item.bundleName,
        item.moduleName,
        (image: string) => {
          if (image) {
            this.icons = { ...this.icons, [item.key]: image };
          }
        },
        ''
      );
    }
  }

  private launch(item: DesktopApp): void {
    this.selected = undefined;
    this.searchOpen = false;
    this.notesOpen = false;
    this.query = '';
    try {
      launcherAbilityManager.startLauncherAbility(
        item.abilityName,
        item.bundleName,
        item.moduleName
      );
    } catch (error) {
      this.notify(`无法打开：${(error as BusinessError).message || '未知错误'}`);
    }
  }

  private launchBundle(bundleName: string): void {
    const item = this.apps.find((entry) => entry.bundleName === bundleName);
    if (item) {
      this.launch(item);
    } else {
      this.openApps();
    }
  }

  private togglePin(item: DesktopApp): void {
    if (this.pins.includes(item.bundleName)) {
      this.pins = this.pins.filter((bundleName) => bundleName !== item.bundleName);
    } else if (this.pins.length < 8) {
      this.pins = [...this.pins, item.bundleName];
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
    this.query = '';
  }

  private openSearch(): void {
    this.searchOpen = true;
    this.notesOpen = false;
    this.tab = 'workspace';
    this.query = '';
  }

  private openNotes(): void {
    this.notesOpen = true;
    this.searchOpen = false;
  }

  private showTasks(): void {
    this.tab = 'tasks';
    this.searchOpen = false;
    this.notesOpen = false;
    this.query = '';
    try {
      windowManager.createRecentWindow();
    } catch (error) {
      this.notify(`任务视图打开失败：${(error as BusinessError).message || '未知错误'}`);
    }
  }

  private openSettings(): void {
    this.launchBundle('com.ohos.settings');
  }

  private saveNote(): void {
    const text = this.noteDraft.trim();
    if (!text) {
      return;
    }
    this.notes = [{
      id: Date.now(),
      text: text,
      createdAt: new Date().toISOString()
    }, ...this.notes].slice(0, 100);
    this.noteDraft = '';
    AppStorage.setOrCreate('duo_quick_notes', this.notes);
    this.notify('速记已保存在本机');
  }

  private deleteNote(id: number): void {
    this.notes = this.notes.filter((note) => note.id !== id);
    AppStorage.setOrCreate('duo_quick_notes', this.notes);
  }

  private noteTime(value: string): string {
    const date = new Date(value);
    return `${this.pad(date.getMonth() + 1)}-${this.pad(date.getDate())} ${this.pad(date.getHours())}:${this.pad(date.getMinutes())}`;
  }

  private notify(message: string): void {
    this.toast = message;
    if (this.toastTimer >= 0) {
      clearTimeout(this.toastTimer);
    }
    this.toastTimer = setTimeout(() => {
      this.toast = '';
      this.toastTimer = -1;
    }, 2600);
  }

  private handleKey(event: KeyEvent): boolean {
    if (event.keyCode === KeyCode.KEYCODE_HOME || event.keyCode === KeyCode.KEYCODE_BACK) {
      if (this.selected) {
        this.selected = undefined;
        return true;
      }
      if (this.searchOpen) {
        this.searchOpen = false;
        return true;
      }
      if (this.notesOpen) {
        this.notesOpen = false;
        return true;
      }
      if (this.tab !== 'workspace') {
        this.openWorkspace();
        return true;
      }
    }
    return false;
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
    if (this.loadError) {
      Text(this.loadError)
        .fontSize(13)
        .fontColor('#FF9B86')
        .padding({ left: 18, bottom: 18, right: 18 })
        .backgroundColor('#15181DE8')
        .borderRadius(12)
        .position({ x: this.compact ? 20 : 32, y: 24 })
    }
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
        Text(`${this.filteredApps.length} 个应用`)
          .fontSize(12)
          .fontColor(MUTED)
        Blank()
        Text('右键打开或固定')
          .fontSize(11)
          .fontColor(FAINT)
      }
      .width('100%')
      .margin({ top: 16, bottom: 12 })

      if (this.filteredApps.length === 0) {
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
            ForEach(this.filteredApps, (item: DesktopApp) => {
              GridItem() {
                this.appTile(item, true)
              }
            })
          }
          .width('100%')
          .columnsTemplate(this.compact ? '1fr 1fr 1fr' : '1fr 1fr 1fr 1fr 1fr')
          .columnsGap(8)
          .rowsGap(6)
          .height(this.appGridHeight)
          .padding({ bottom: 34 })
        }
        .width('100%')
        .height('100%')
        .align(Alignment.TopStart)
      }
    }
    .width('100%')
    .height('100%')
    .padding({ left: this.compact ? 20 : 40, right: this.compact ? 20 : 40, top: 20, bottom: 112 })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private tasksView() {
    Column() {
      Text('任务视图')
        .fontSize(31)
        .fontColor(INK)
        .fontWeight(FontWeight.Light)
        .margin({ top: 20 })
      Text('系统任务视图已打开。选择任务卡片切换应用，按 HOME 返回工作台。')
        .fontSize(14)
        .fontColor(MUTED)
        .margin({ top: 10 })

      Row() {
        Button('重新打开任务视图') {
          this.showTasks()
        }
        .fontSize(13)
        .fontColor(Color.White)
        .backgroundColor(ACCENT)
        .borderRadius(12)
        .height(40)

        Button('返回工作台') {
          this.openWorkspace()
        }
        .fontSize(13)
        .fontColor(MUTED)
        .backgroundColor('#FFFFFF0C')
        .borderRadius(12)
        .height(40)
        .margin({ left: 12 })
      }
      .margin({ top: 26 })
    }
    .width('100%')
    .height('100%')
    .padding({ left: this.compact ? 22 : 42, right: this.compact ? 22 : 42, bottom: 100 })
    .alignItems(HorizontalAlign.Start)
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

      Text(`${this.filteredApps.length} 个结果`)
        .fontSize(11)
        .fontColor(MUTED)
        .margin({ top: 13, bottom: 8 })

      if (this.filteredApps.length === 0) {
        Text('没有找到匹配的应用')
          .fontSize(14)
          .fontColor(MUTED)
          .margin({ top: 55 })
      } else {
        Scroll() {
          Grid() {
            ForEach(this.filteredApps, (item: DesktopApp) => {
              GridItem() {
                this.appTile(item)
              }
            })
          }
          .columnsTemplate(this.compact ? '1fr 1fr 1fr' : '1fr 1fr 1fr 1fr 1fr')
          .columnsGap(8)
          .rowsGap(5)
          .width('100%')
          .height(this.searchGridHeight)
        }
        .width('100%')
        .height(this.compact ? this.screenHeight - 280 : 410)
        .align(Alignment.TopStart)
      }
    }
    .width(this.compact ? '90%' : 690)
    .padding(25)
    .borderRadius(23)
    .backgroundColor('#22262BF5')
    .border({ width: 1, color: '#FFFFFF20' })
    .shadow({ radius: 28, color: '#00000066', offsetX: 0, offsetY: 14 })
  }

  @Builder
  private notesPanel() {
    Column() {
      Row() {
        Column() {
          Text('速记')
            .fontSize(22)
            .fontColor(INK)
            .fontWeight(FontWeight.Medium)
          Text('想法先留下来，再慢慢整理')
            .fontSize(12)
            .fontColor(MUTED)
            .margin({ top: 4 })
        }
        .alignItems(HorizontalAlign.Start)

        Blank()

        Button('完成') {
          this.notesOpen = false
        }
        .fontSize(12)
        .fontColor(INK)
        .backgroundColor('#FFFFFF0C')
        .borderRadius(11)
        .height(36)
      }
      .width('100%')

      TextArea({ value: this.noteDraft, placeholder: '写点什么…' })
        .width('100%')
        .height(116)
        .backgroundColor('#FFFFFF0A')
        .borderRadius(15)
        .fontColor(INK)
        .fontSize(14)
        .placeholderColor(FAINT)
        .margin({ top: 19 })
        .onChange((value: string) => {
          this.noteDraft = value
        })

      Button('保存速记') {
        this.saveNote()
      }
      .width('100%')
      .height(40)
      .fontSize(13)
      .fontColor(Color.White)
      .backgroundColor(ACCENT)
      .borderRadius(12)
      .enabled(this.noteDraft.trim().length > 0)
      .margin({ top: 9 })

      Text(`最近记录 · ${this.notes.length}`)
        .fontSize(11)
        .fontColor(FAINT)
        .margin({ top: 18, bottom: 9 })

      Scroll() {
        Column() {
          if (this.notes.length === 0) {
            Text('还没有速记')
              .fontSize(13)
              .fontColor(MUTED)
              .margin({ top: 30 })
          }
          ForEach(this.notes, (note: QuickNote) => {
            Row() {
              Column() {
                Text(note.text)
                  .fontSize(13)
                  .fontColor(INK)
                  .maxLines(3)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(this.noteTime(note.createdAt))
                  .fontSize(10)
                  .fontColor(FAINT)
                  .margin({ top: 7 })
              }
              .alignItems(HorizontalAlign.Start)

              Blank()

              Button('删除') {
                this.deleteNote(note.id)
              }
              .fontSize(11)
              .fontColor(FAINT)
              .backgroundColor('#00000000')
              .height(30)
            }
            .width('100%')
            .padding({ top: 12, bottom: 12, left: 14, right: 14 })
            .margin({ bottom: 8 })
            .borderRadius(13)
            .backgroundColor('#FFFFFF07')
          })
        }
        .width('100%')
        .padding({ right: 3 })
      }
      .width('100%')
      .height(this.compact ? this.screenHeight - 395 : 290)
      .align(Alignment.TopStart)
    }
    .width(this.compact ? '92%' : 620)
    .height(this.compact ? this.screenHeight - 90 : 650)
    .padding(25)
    .borderRadius(23)
    .backgroundColor('#22262BF5')
    .border({ width: 1, color: '#FFFFFF20' })
    .shadow({ radius: 28, color: '#00000066', offsetX: 0, offsetY: 14 })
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
        Button('打开') {
          this.launch(item)
        }
        .fontSize(13)
        .fontColor(Color.White)
        .backgroundColor(ACCENT)
        .borderRadius(11)
        .height(39)

        Button(this.pins.includes(item.bundleName) ? '取消固定' : '固定到工作台') {
          this.togglePin(item)
        }
        .fontSize(13)
        .fontColor(INK)
        .backgroundColor('#FFFFFF10')
        .borderRadius(11)
        .height(39)
        .margin({ left: 10 })
      }
      .margin({ top: 23 })
    }
    .width(this.compact ? '88%' : 430)
    .padding(26)
    .borderRadius(21)
    .backgroundColor('#25292FF5')
    .border({ width: 1, color: '#FFFFFF20' })
    .shadow({ radius: 28, color: '#00000066', offsetX: 0, offsetY: 14 })
  }

  build() {
    const selectedApp = this.selected;
    Stack() {
      Image($rawfile('tnt-desktop-wallpaper.jpg'))
        .width('100%')
        .height('100%')
        .objectFit(ImageFit.Cover)

      Column() {
        if (this.tab === 'workspace') {
          this.workspaceView()
        } else if (this.tab === 'apps') {
          this.appsView()
        } else {
          this.tasksView()
        }

        Blank()

        if (!this.compact) {
          Row() {
            this.dockButton('01', '应用', this.tab === 'apps', () => this.openApps())
            this.dockButton('03', '任务', this.tab === 'tasks', () => this.showTasks())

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

          if (this.pinnedApps.length > 0) {
            ForEach(this.pinnedApps.slice(0, 5), (item: DesktopApp) => {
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
          this.dockButton('03', '任务', this.tab === 'tasks', () => this.showTasks())

          Divider()
            .height(28)
            .color(LINE)
            .margin({ left: 11, right: 11 })

          this.dockButton('04', '速记', this.notesOpen, () => this.openNotes())
          this.dockButton('05', '搜索', this.searchOpen, () => this.openSearch())
        }
        .width(this.compact ? '98%' : 'auto')
        .height(76)
        .padding({ left: 12, right: 12 })
        .margin({ bottom: 14 })
        .borderRadius(22)
        .backgroundColor('#171A1FE8')
        .border({ width: 1, color: '#FFFFFF1C' })
        .shadow({ radius: 20, color: '#00000055', offsetX: 0, offsetY: 8 })
        .alignItems(HorizontalAlign.Center)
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
          .position({ x: this.compact ? 24 : this.screenWidth / 2 - 110, y: this.screenHeight - 116 })
      }

      if (selectedApp) {
        Column() {
          Blank()
          Row() {
            this.appDetails(selectedApp)
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
          Blank()
        }
        .width('100%')
        .height('100%')
        .backgroundColor('#090B0FB8')
        .onClick(() => {
          this.selected = undefined
        })
      }

      if (this.searchOpen) {
        Column() {
          Blank()
          Row() {
            this.searchPanel()
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
          Blank()
        }
        .width('100%')
        .height('100%')
        .backgroundColor('#090B0FC4')
        .onClick(() => {
          this.searchOpen = false
        })
      }

      if (this.notesOpen) {
        Column() {
          Blank()
          Row() {
            this.notesPanel()
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
          Blank()
        }
        .width('100%')
        .height('100%')
        .backgroundColor('#090B0FC4')
        .onClick(() => {
          this.notesOpen = false
        })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#181B20')
    .onKeyEvent((event: KeyEvent) => this.handleKey(event))
  }
}
