import UIAbility from '@ohos.app.ability.UIAbility';
import Want from '@ohos.app.ability.Want';
import window from '@ohos.window';
import { PhoneLinkService } from '../services/PhoneLinkService';

export default class EntryAbility extends UIAbility {
  onCreate(want: Want): void {
    PhoneLinkService.initialize(this.context);
  }

  onDestroy(): void {
    PhoneLinkService.shutdown();
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    windowStage.loadContent('pages/Index');
  }
}
