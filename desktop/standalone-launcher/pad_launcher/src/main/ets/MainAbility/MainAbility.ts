import ServiceExtension from '@ohos.app.ability.ServiceExtensionAbility';
import Want from '@ohos.app.ability.Want';
import { BusinessError } from '@ohos.base';
import hilog from '@ohos.hilog';
import window from '@ohos.window';
import { DesktopServices } from '../services/DesktopServices';
import { CrossDeviceService } from '../services/CrossDeviceService';

const DESKTOP_WINDOW_NAME = 'RevolutionDesktop';
const DOMAIN = 0xD001100;
const TAG = 'RevolutionLauncher';

export default class MainAbility extends ServiceExtension {
  private desktopWindow?: window.Window;
  private creatingWindow?: Promise<window.Window | undefined>;
  private destroyed: boolean = false;

  onCreate(want: Want): void {
    this.context.area = 0;
    DesktopServices.initialize(this.context);
    CrossDeviceService.initialize(this.context);
    this.context.startAbility({
      bundleName: 'com.ohos.launcher',
      moduleName: 'pad_launcher',
      abilityName: 'DesktopAbility'
    }).catch((error: BusinessError) => {
      this.logError('start DesktopAbility', error);
      this.showDesktop();
    });
  }

  onRequest(want: Want, startId: number): void {
    this.showDesktop();
  }

  onDestroy(): void {
    this.destroyed = true;
    void CrossDeviceService.setDiscoveryEnabled(false);
    const desktopWindow = this.desktopWindow;
    this.desktopWindow = undefined;
    if (desktopWindow) {
      desktopWindow.destroy().catch((error: BusinessError) => {
        this.logError('destroy desktop window', error);
      });
      return;
    }
    try {
      const existingWindow = window.findWindow(DESKTOP_WINDOW_NAME);
      if (existingWindow !== undefined) {
        existingWindow.destroy().catch((error: BusinessError) => {
          this.logError('destroy existing desktop window', error);
        });
      }
    } catch (error) {
      this.logError('find desktop window during destroy', error);
    }
  }

  private showDesktop(): void {
    if (this.destroyed) {
      return;
    }
    if (this.desktopWindow) {
      this.showWindow(this.desktopWindow);
      return;
    }
    if (!this.creatingWindow) {
      this.creatingWindow = this.createDesktopWindow();
    }
    this.creatingWindow.then((desktopWindow?: window.Window) => {
      this.creatingWindow = undefined;
      if (desktopWindow && !this.destroyed) {
        this.showWindow(desktopWindow);
      }
    });
  }

  private async createDesktopWindow(): Promise<window.Window | undefined> {
    try {
      const existingWindow = window.findWindow(DESKTOP_WINDOW_NAME);
      if (existingWindow !== undefined) {
        this.desktopWindow = existingWindow;
        return existingWindow;
      }
    } catch (error) {
      this.logError('find desktop window before creation', error);
    }

    const configuration: window.Configuration = {
      name: DESKTOP_WINDOW_NAME,
      windowType: window.WindowType.TYPE_DESKTOP,
      ctx: this.context
    };
    let desktopWindow: window.Window | undefined;
    try {
      desktopWindow = await window.createWindow(configuration);
      this.desktopWindow = desktopWindow;
    } catch (error) {
      this.logError('create desktop window', error);
      return undefined;
    }
    try {
      await desktopWindow.setUIContent('pages/EntryView');
      let shown = false;
      for (let attempt = 0; attempt < 10; attempt++) {
        try {
          await desktopWindow.showWindow();
          shown = true;
          break;
        } catch (showError) {
          this.logError(`show desktop window attempt ${attempt + 1}`, showError);
          if (attempt < 9) {
            await new Promise<void>((resolve) => setTimeout(resolve, 1500));
          }
        }
      }
      if (!shown) {
        throw new Error('desktop window remained hidden');
      }
      await desktopWindow.setWindowTouchable(true);
      await desktopWindow.setWindowFocusable(true);
      return desktopWindow;
    } catch (error) {
      this.logError('show desktop window, trying app window fallback', error);
      this.desktopWindow = undefined;
      desktopWindow.destroy().catch((destroyError: BusinessError) => {
        this.logError('destroy desktop window after show failure', destroyError);
      });
    }
    return this.createFallbackWindow();
  }

  private async createFallbackWindow(): Promise<window.Window | undefined> {
    let fallback: window.Window | undefined;
    try {
      fallback = await window.createWindow({
        name: DESKTOP_WINDOW_NAME,
        windowType: window.WindowType.TYPE_FLOAT,
        ctx: this.context
      });
      await fallback.setUIContent('pages/EntryView');
      await fallback.setWindowLayoutFullScreen(true);
      await fallback.showWindow();
      await fallback.setWindowTouchable(true);
      await fallback.setWindowFocusable(true);
      this.desktopWindow = fallback;
      return fallback;
    } catch (error) {
      this.logError('create fallback app window', error);
      if (fallback) {
        fallback.destroy().catch(() => undefined);
      }
      return undefined;
    }
  }

  private showWindow(desktopWindow: window.Window): void {
    desktopWindow.showWindow().then(() => {
      hilog.info(DOMAIN, TAG, 'Desktop window shown');
    }).catch((error: BusinessError) => {
      this.logError('show desktop window', error);
    });
  }

  private logError(operation: string, error: unknown): void {
    const businessError = error as BusinessError;
    hilog.error(DOMAIN, TAG, '%{public}s failed: code=%{public}d message=%{public}s',
      operation, businessError.code ?? -1, businessError.message ?? String(error));
  }
}
