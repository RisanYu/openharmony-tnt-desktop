import UIAbility from '@ohos.app.ability.UIAbility';
import type AbilityConstant from '@ohos.app.ability.AbilityConstant';
import type Want from '@ohos.app.ability.Want';
import window from '@ohos.window';
import hilog from '@ohos.hilog';

const DOMAIN = 0xD001100;
const TAG = 'RevolutionDesktopAbility';

export default class DesktopAbility extends UIAbility {
  onCreate(_want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, TAG, 'Desktop UI ability created');
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    windowStage.loadContent('pages/EntryView').then(() => {
      const mainWindow = windowStage.getMainWindowSync();
      return mainWindow.setWindowLayoutFullScreen(true).then(() => {
        return mainWindow.setWindowTouchable(true);
      }).then(() => {
        return mainWindow.setWindowFocusable(true);
      });
    }).then(() => {
      hilog.info(DOMAIN, TAG, 'Desktop UI shown');
    }).catch((error: Error) => {
      hilog.error(DOMAIN, TAG, 'load desktop UI failed: %{public}s', error.message);
    });
  }
}
