import ServiceExtension from '@ohos.app.ability.ServiceExtensionAbility';
import Want from '@ohos.app.ability.Want';
import { BusinessError } from '@ohos.base';
import hilog from '@ohos.hilog';
import { DesktopServices } from '../services/DesktopServices';
import { CrossDeviceService } from '../services/CrossDeviceService';

const DOMAIN = 0xD001100;
const TAG = 'RevolutionLauncher';

// Transpiled launcher entry: a pure ServiceExtension that owns no window of its
// own. It brings up the standard DesktopAbility (UIAbility) whose WindowStage is
// created and composited by the system, so the launcher no longer depends on the
// app-side window.createWindow path (which needs libwindow.z.so).
export default class MainAbility extends ServiceExtension {
  onCreate(_want: Want): void {
    this.context.area = 0;
    DesktopServices.initialize(this.context);
    CrossDeviceService.initialize(this.context);
    this.bringUpDesktop();
  }

  onRequest(_want: Want, _startId: number): void {
    this.bringUpDesktop();
  }

  onDestroy(): void {
    void CrossDeviceService.setDiscoveryEnabled(false);
  }

  private bringUpDesktop(): void {
    this.context.startAbility({
      bundleName: 'com.ohos.launcher',
      moduleName: 'pad_launcher',
      abilityName: 'DesktopAbility'
    }).catch((error: BusinessError) => {
      hilog.error(DOMAIN, TAG, 'start DesktopAbility failed: code=%{public}d message=%{public}s',
        error.code ?? -1, error.message ?? String(error));
    });
  }
}