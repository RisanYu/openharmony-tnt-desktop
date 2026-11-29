import ServiceExtension from '@ohos.app.ability.ServiceExtensionAbility';
import Want from '@ohos.app.ability.Want';
import window from '@ohos.window';
import { DesktopServices } from '../services/DesktopServices';
import { CrossDeviceService } from '../services/CrossDeviceService';

const DESKTOP_WINDOW_NAME = 'RevolutionDesktop';

export default class MainAbility extends ServiceExtension {
  onCreate(want: Want): void {
    this.context.area = 0;
    DesktopServices.initialize(this.context);
    CrossDeviceService.initialize(this.context);
    this.showDesktop();
  }

  onRequest(want: Want, startId: number): void {
    this.showDesktop();
  }

  onDestroy(): void {
    try {
      const desktopWindow = window.findWindow(DESKTOP_WINDOW_NAME);
      desktopWindow.destroy();
    } catch (error) {
    }
  }

  private showDesktop(): void {
    try {
      const existingWindow = window.findWindow(DESKTOP_WINDOW_NAME);
      if (existingWindow !== undefined) {
        existingWindow.showWindow().catch(() => undefined);
        return;
      }
    } catch (error) {
    }

    const configuration: window.Configuration = {
      name: DESKTOP_WINDOW_NAME,
      windowType: window.WindowType.TYPE_DESKTOP,
      ctx: this.context
    };
    window.createWindow(configuration).then((desktopWindow: window.Window) => {
      desktopWindow.setUIContent('pages/EntryView').then(() => {
        desktopWindow.showWindow().catch(() => undefined);
      }).catch(() => {
        desktopWindow.destroy();
      });
    }).catch(() => undefined);
  }
}
