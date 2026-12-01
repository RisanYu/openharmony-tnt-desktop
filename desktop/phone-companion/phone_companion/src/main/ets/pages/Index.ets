import common from '@ohos.app.ability.common';
import picker from '@ohos.file.picker';
import { CrossDeviceApp, CrossDeviceDiscoveredDevice } from '../services/CrossDeviceProtocol';
import { PhoneLinkService, PhoneLinkSnapshot } from '../services/PhoneLinkService';

@Entry
@Component
struct Index {
  @State address: string = '';
  @State token: string = '';
  @State deviceName: string = 'Revolution 手机';
  @State status: string = '输入电脑 IP 与桌面配对码';
  @State paired: boolean = false;
  @State connected: boolean = false;
  @State desktopName: string = '';
  @State lastTransfer: string = '';
  @State receivedPath: string = '';
  @State receivedName: string = '';
  @State receivedId: string = '';
  @State connecting: boolean = false;
  @State settingsLoaded: boolean = false;
  @State discoveryScanning: boolean = false;
  @State discoveredDesktops: CrossDeviceDiscoveredDevice[] = [];
  @State manualApps: CrossDeviceApp[] = [];
  @State appName: string = '';
  @State bundleName: string = '';
  @State abilityName: string = '';
  @State moduleName: string = '';
  private listener?: (snapshot: PhoneLinkSnapshot) => void;

  aboutToAppear(): void {
    PhoneLinkService.initialize(getContext(this) as common.UIAbilityContext);
    this.listener = (snapshot: PhoneLinkSnapshot) => this.onLinkChange(snapshot);
    PhoneLinkService.addListener(this.listener);
  }

  aboutToDisappear(): void {
    if (this.listener) {
      PhoneLinkService.removeListener(this.listener);
      this.listener = undefined;
    }
  }

  build() {
    Column() {
      Row() {
        Column() {
          Text('REVOLUTION III  /  TNT LINK')
            .fontSize(10)
            .fontColor('#C92A32')
            .letterSpacing(1.1)
          Text('手机伴端')
            .fontSize(26)
            .fontColor('#17191D')
            .fontWeight(FontWeight.Bold)
            .margin({ top: 4 })
        }
        .layoutWeight(1)
        Text(this.paired ? '已配对' : (this.connected ? '已连接' : '未连接'))
          .fontSize(11)
          .fontColor(this.paired ? '#277A4B' : '#777D87')
          .padding({ left: 12, right: 12, top: 7, bottom: 7 })
          .borderRadius(14)
          .backgroundColor(this.paired ? '#277A4B12' : '#777D8712')
      }
      .width('100%')

      Text(this.status)
        .fontSize(12)
        .fontColor('#555B66')
        .width('100%')
        .margin({ top: 18, bottom: 10 })

      Button(this.discoveryScanning ? '正在发现电脑…' : '发现局域网电脑')
        .width('100%')
        .height(42)
        .fontSize(13)
        .backgroundColor('#202329')
        .margin({ bottom: 12 })
        .enabled(!this.connecting && !this.discoveryScanning)
        .onClick(() => this.discoverDesktops())

      if (this.discoveredDesktops.length > 0) {
        ForEach(this.discoveredDesktops.slice(0, 4), (device: CrossDeviceDiscoveredDevice) => {
          Row() {
            Column() {
              Text(device.name)
                .fontSize(13)
                .fontColor('#202329')
              Text(device.address)
                .fontSize(10)
                .fontColor('#858A93')
                .margin({ top: 3 })
            }
            .layoutWeight(1)
            Text('使用')
              .fontSize(11)
              .fontColor('#C92A32')
              .padding({ left: 12, right: 8, top: 8, bottom: 8 })
              .onClick(() => {
                this.address = device.address;
                this.status = `已选择 ${device.name}，请输入配对码`;
              })
          }
          .width('100%')
          .padding(11)
          .margin({ bottom: 7 })
          .borderRadius(10)
          .backgroundColor('#FFFFFF8C')
        })
      }

      Scroll() {
        Column() {
          if (this.desktopName.length > 0) {
            Text(`电脑：${this.desktopName}`)
              .fontSize(12)
              .fontColor('#277A4B')
              .width('100%')
              .margin({ bottom: 12 })
          }

          Text('电脑 IP')
            .fontSize(11)
            .fontColor('#777D87')
            .alignSelf(ItemAlign.Start)
          TextInput({ text: this.address, placeholder: '例如 192.168.1.10' })
            .fontSize(15)
            .height(44)
            .backgroundColor('#FFFFFFB8')
            .borderRadius(10)
            .padding({ left: 12, right: 12 })
            .onChange((value: string) => { this.address = value; })

          Text('配对码')
            .fontSize(11)
            .fontColor('#777D87')
            .alignSelf(ItemAlign.Start)
            .margin({ top: 12 })
          TextInput({ text: this.token, placeholder: '桌面无线 TNT 面板中的配对码' })
            .type(InputType.Password)
            .fontSize(15)
            .height(44)
            .backgroundColor('#FFFFFFB8')
            .borderRadius(10)
            .padding({ left: 12, right: 12 })
            .onChange((value: string) => { this.token = value; })

          Text('手机名称')
            .fontSize(11)
            .fontColor('#777D87')
            .alignSelf(ItemAlign.Start)
            .margin({ top: 12 })
          TextInput({ text: this.deviceName })
            .fontSize(15)
            .height(44)
            .backgroundColor('#FFFFFFB8')
            .borderRadius(10)
            .padding({ left: 12, right: 12 })
            .onChange((value: string) => { this.deviceName = value; })

          Button(this.connecting ? '正在连接…' : '连接并配对')
            .width('100%')
            .height(44)
            .fontSize(14)
            .backgroundColor('#C92A32')
            .margin({ top: 16 })
            .enabled(!this.connecting)
            .onClick(() => this.connect())

          if (this.connected) {
            Button('断开连接')
              .width('100%')
              .height(42)
              .fontSize(13)
              .backgroundColor('#202329')
              .margin({ top: 8 })
              .onClick(() => PhoneLinkService.disconnect())
          }

          Button('选择文件发送到电脑')
            .width('100%')
            .height(42)
            .fontSize(13)
            .backgroundColor('#202329')
            .margin({ top: 18 })
            .enabled(this.paired)
            .onClick(() => this.selectFile())

          if (this.lastTransfer.length > 0) {
            Text(this.lastTransfer)
              .fontSize(11)
              .fontColor('#277A4B')
              .width('100%')
              .margin({ top: 10 })
          }

          if (this.receivedPath.length > 0) {
            Button('导出最近接收文件')
              .width('100%')
              .height(38)
              .fontSize(11)
              .backgroundColor('#C92A3212')
              .fontColor('#C92A32')
              .margin({ top: 8 })
              .onClick(() => this.exportReceivedFile())
          }

          Text('手动应用清单')
            .fontSize(15)
            .fontColor('#202329')
            .fontWeight(FontWeight.Medium)
            .alignSelf(ItemAlign.Start)
            .margin({ top: 24, bottom: 4 })
          Text('系统签名版本可自动枚举应用；普通部署在权限不足时使用此清单。')
            .fontSize(10)
            .fontColor('#858A93')
            .lineHeight(16)
            .width('100%')
            .margin({ bottom: 10 })

          TextInput({ text: this.appName, placeholder: '显示名称' })
            .fontSize(13)
            .height(40)
            .backgroundColor('#FFFFFFB8')
            .borderRadius(9)
            .padding({ left: 11, right: 11 })
            .onChange((value: string) => { this.appName = value; })
          TextInput({ text: this.bundleName, placeholder: 'bundleName' })
            .fontSize(13)
            .height(40)
            .backgroundColor('#FFFFFFB8')
            .borderRadius(9)
            .margin({ top: 7 })
            .padding({ left: 11, right: 11 })
            .onChange((value: string) => { this.bundleName = value; })
          TextInput({ text: this.abilityName, placeholder: 'abilityName' })
            .fontSize(13)
            .height(40)
            .backgroundColor('#FFFFFFB8')
            .borderRadius(9)
            .margin({ top: 7 })
            .padding({ left: 11, right: 11 })
            .onChange((value: string) => { this.abilityName = value; })
          TextInput({ text: this.moduleName, placeholder: 'moduleName' })
            .fontSize(13)
            .height(40)
            .backgroundColor('#FFFFFFB8')
            .borderRadius(9)
            .margin({ top: 7 })
            .padding({ left: 11, right: 11 })
            .onChange((value: string) => { this.moduleName = value; })
          Button('添加应用')
            .width('100%')
            .height(38)
            .fontSize(12)
            .backgroundColor('#C92A3212')
            .fontColor('#C92A32')
            .margin({ top: 8 })
            .onClick(() => this.addManualApp())

          ForEach(this.manualApps, (app: CrossDeviceApp, index: number) => {
            Row() {
              Column() {
                Text(app.name)
                  .fontSize(12)
                  .fontColor('#202329')
                Text(`${app.bundleName} / ${app.abilityName}`)
                  .fontSize(9)
                  .fontColor('#858A93')
                  .margin({ top: 3 })
              }
              .layoutWeight(1)
              Text('删除')
                .fontSize(11)
                .fontColor('#C92A32')
                .padding({ left: 10, right: 6, top: 8, bottom: 8 })
                .onClick(() => this.removeManualApp(index))
            }
            .width('100%')
            .padding(11)
            .margin({ top: 8 })
            .borderRadius(10)
            .backgroundColor('#FFFFFF8C')
          })

          Text('仅支持已实现的局域网发现、配对、双向文件传输和桌面请求打开手机应用。远程画面与输入注入仍需要系统级能力，尚未作为已验证功能。发现使用项目开放的 UDP 协议，不等同于华为分享或私有软总线；其他平台需实现同一协议或使用伴端应用。无线 TNT 使用明文局域网传输，尚未提供端到端加密，请勿在不可信网络中传输敏感文件。配对码与设置保存在本机，未加密。')
            .fontSize(10)
            .fontColor('#858A93')
            .lineHeight(16)
            .width('100%')
            .margin({ top: 22, bottom: 20 })
        }
        .width('100%')
        .padding(2)
      }
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .align(Alignment.Top)
    }
    .width('100%')
    .height('100%')
    .padding({ left: 20, right: 20, top: 28, bottom: 12 })
    .backgroundColor('#F2F0EC')
  }

  private onLinkChange(snapshot: PhoneLinkSnapshot): void {
    this.connected = snapshot.connected;
    this.paired = snapshot.paired;
    this.desktopName = snapshot.desktopName;
    this.status = snapshot.status;
    this.lastTransfer = snapshot.lastTransfer;
    this.receivedPath = snapshot.receivedPath;
    this.receivedName = snapshot.receivedName;
    this.receivedId = snapshot.receivedId;
    this.discoveryScanning = snapshot.discoveryScanning;
    this.discoveredDesktops = snapshot.discoveredDevices;
    this.manualApps = snapshot.settings.manualApps;
    if (!this.settingsLoaded) {
      this.address = snapshot.settings.address;
      this.token = snapshot.settings.token;
      this.deviceName = snapshot.settings.deviceName;
      this.settingsLoaded = true;
    }
  }

  private discoverDesktops(): void {
    PhoneLinkService.discoverDesktops().catch((error: Error) => {
      this.status = error.message || '局域网发现失败';
    });
  }

  private connect(): void {
    this.connecting = true;
    PhoneLinkService.connect(this.address, this.token, this.deviceName).then(() => {
      this.status = '已发送配对请求';
    }).catch((error: Error) => {
      this.status = error.message || '连接失败';
    }).finally(() => {
      this.connecting = false;
    });
  }

  private selectFile(): void {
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
      this.status = '正在发送文件…';
      PhoneLinkService.sendFile(uri, fileName).then(() => {
        this.status = '文件已发送';
      }).catch((error: Error) => {
        this.status = error.message || '文件发送失败';
      });
    }).catch(() => {
      this.status = '未选择文件';
    });
  }

  private exportReceivedFile(): void {
    if (this.receivedPath.length === 0) {
      this.status = '没有可导出的接收文件';
      return;
    }
    const sourcePath = this.receivedPath;
    const sourceName = this.receivedName || 'received-file.bin';
    const sourceId = this.receivedId;
    const options = new picker.DocumentSaveOptions();
    options.newFileNames = [sourceName];
    const documentPicker = new picker.DocumentViewPicker();
    documentPicker.save(options).then((uris: string[]) => {
      if (uris.length === 0) {
        return;
      }
      this.status = '正在导出文件…';
      PhoneLinkService.exportReceivedFile(uris[0], sourcePath, sourceName, sourceId).then(() => {
        this.status = '接收文件已导出';
      }).catch((error: Error) => {
        this.status = error.message || '导出失败';
      });
    }).catch(() => {
      this.status = '未选择保存位置';
    });
  }

  private addManualApp(): void {
    const name = this.appName.trim();
    const bundle = this.bundleName.trim();
    const ability = this.abilityName.trim();
    const module = this.moduleName.trim();
    if (name.length === 0 || bundle.length === 0 || ability.length === 0 || module.length === 0) {
      this.status = '请完整填写手动应用信息';
      return;
    }
    const duplicate = this.manualApps.some((app: CrossDeviceApp): boolean => {
      return app.bundleName === bundle && app.abilityName === ability && app.moduleName === module;
    });
    if (duplicate) {
      this.status = '该应用已在清单中';
      return;
    }
    const app: CrossDeviceApp = {
      bundleName: bundle,
      abilityName: ability,
      moduleName: module,
      name
    };
    PhoneLinkService.setManualApps(this.manualApps.concat(app));
    this.appName = '';
    this.bundleName = '';
    this.abilityName = '';
    this.moduleName = '';
  }

  private removeManualApp(index: number): void {
    const apps = this.manualApps.slice();
    apps.splice(index, 1);
    PhoneLinkService.setManualApps(apps);
  }
}
