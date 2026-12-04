import UIAbility from '@ohos.app.ability.UIAbility';
import type AbilityConstant from '@ohos.app.ability.AbilityConstant';
import type Want from '@ohos.app.ability.Want';
import window from '@ohos.window';
import display from '@ohos.display';
import hilog from '@ohos.hilog';

const DOMAIN = 0xA00000;
const TAG = 'DuoAbility';

export default class DesktopAbility extends UIAbility {
  onCreate(_want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, TAG, 'Desktop UI ability created');
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    // Fullscreen + undecorated before the start window settles, so the boot
    // splash is a pure black full screen instead of a windowed frame.
    this.makeFullScreen(windowStage).then(() => {
      hilog.info(DOMAIN, TAG, 'window prepared for splash');
    });
    windowStage.loadContent('pages/EntryView').then(() => {
      hilog.info(DOMAIN, TAG, 'Desktop content loaded');
      return this.makeFullScreen(windowStage);
    }).then(() => {
      hilog.info(DOMAIN, TAG, 'Desktop UI shown');
    }).catch((error: Error) => {
      hilog.error(DOMAIN, TAG, 'load desktop UI failed: %{public}s', error.message);
    });
  }

  private async makeFullScreen(windowStage: window.WindowStage): Promise<void> {
    hilog.info(DOMAIN, TAG, 'makeFullScreen begin');
    try {
      const mainWindow = windowStage.getMainWindowSync();
      hilog.info(DOMAIN, TAG, 'main window ok');
      try {
        await mainWindow.setWindowSystemBarEnable([]);
        hilog.info(DOMAIN, TAG, 'system bars disabled');
      } catch (barError) {
        hilog.warn(DOMAIN, TAG, 'system bar hide skipped: %{public}s',
          (barError as Error).message);
      }
      try {
        await mainWindow.setWindowLayoutFullScreen(true);
        hilog.info(DOMAIN, TAG, 'layout fullscreen ok');
      } catch (layoutError) {
        hilog.warn(DOMAIN, TAG, 'full screen layout skipped: %{public}s',
          (layoutError as Error).message);
      }
      try {
        // The start window is centered on the window rect; make it span the
        // whole display so the boot logo lands in the middle of the screen.
        const screen = display.getDefaultDisplaySync();
        await mainWindow.moveWindowTo(0, 0);
        await mainWindow.resize(screen.width, screen.height);
        hilog.info(DOMAIN, TAG, 'window sized to display %{public}dx%{public}d',
          screen.width, screen.height);
      } catch (sizeError) {
        hilog.warn(DOMAIN, TAG, 'window resize skipped: %{public}s', (sizeError as Error).message);
      }
      try {
        await mainWindow.setWindowMode(window.WindowMode.FULLSCREEN);
        hilog.info(DOMAIN, TAG, 'window mode fullscreen ok');
      } catch (modeError) {
        hilog.warn(DOMAIN, TAG, 'fullscreen mode skipped: %{public}s', (modeError as Error).message);
      }
      try {
        await mainWindow.setWindowTouchable(true);
        await mainWindow.setWindowFocusable(true);
      } catch (focusError) {
        hilog.warn(DOMAIN, TAG, 'touch/focus skipped: %{public}s', (focusError as Error).message);
      }
      try {
        await mainWindow.setWindowDecorVisible(false);
        hilog.info(DOMAIN, TAG, 'window decor hidden');
      } catch (decorError) {
        hilog.warn(DOMAIN, TAG, 'decor hide skipped: %{public}s', (decorError as Error).message);
      }
    } catch (windowError) {
      hilog.warn(DOMAIN, TAG, 'main window unavailable: %{public}s', (windowError as Error).message);
    }
  }
}