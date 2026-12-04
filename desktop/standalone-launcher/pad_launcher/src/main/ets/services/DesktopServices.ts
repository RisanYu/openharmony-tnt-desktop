import common from '@ohos.app.ability.common';
import StartOptions from '@ohos.app.ability.StartOptions';
import launcherBundleManager from '@ohos.bundle.launcherBundleManager';
import util from '@ohos.util';
import hilog from '@ohos.hilog';
import { BusinessError } from '@ohos.base';

const CURRENT_USER_ID = -2;
// AbilityConstant.WindowMode.WINDOW_MODE_FLOATING: TNT 2.0 opens phone apps
// as freeform windows instead of taking over the whole screen.
const WINDOW_MODE_FLOATING = 102;

export interface FloatingWindowBounds {
  left: number;
  top: number;
  width: number;
  height: number;
}

export interface AppDescriptor {
  appId: string;
  bundleName: string;
  abilityName: string;
  moduleName: string;
  name: string;
  system: boolean;
  iconId: number;
}

export class DesktopServices {
  private static context: common.ServiceExtensionContext | undefined = undefined;

  static initialize(context: common.ServiceExtensionContext): void {
    DesktopServices.context = context;
  }

  static async listApps(): Promise<AppDescriptor[]> {
    const infos = await launcherBundleManager.getAllLauncherAbilityInfo(CURRENT_USER_ID);
    hilog.info(0x0000, 'DuoDesktop', 'listApps raw infos=%{public}d', infos.length);
    const result: AppDescriptor[] = [];
    for (let index = 0; index < infos.length; index++) {
      const info = infos[index];
      const element = info.elementName;
      const bundleName = element.bundleName;
      const abilityName = element.abilityName || '';
      const moduleName = element.moduleName || '';
      if (bundleName === 'com.ohos.launcher' || abilityName.length === 0) {
        continue;
      }
      const name = await DesktopServices.readName(info);
      result.push({
        appId: bundleName + abilityName + moduleName,
        bundleName: bundleName,
        abilityName: abilityName,
        moduleName: moduleName,
        name: name,
        system: info.applicationInfo.systemApp,
        iconId: info.iconId
      });
    }
    hilog.info(0x0000, 'DuoDesktop', 'listApps kept=%{public}d', result.length);
    for (let index = 0; index < result.length && index < 6; index++) {
      hilog.info(0x0000, 'DuoDesktop', 'app %{public}d %{public}s/%{public}s label=%{public}s',
        index, result[index].bundleName, result[index].abilityName, result[index].name);
    }
    return result;
  }

  static async launch(bundleName: string, abilityName: string, moduleName: string,
    bounds?: FloatingWindowBounds): Promise<void> {
    if (DesktopServices.context === undefined) {
      throw new Error('Launcher context unavailable');
    }
    const want = {
      bundleName: bundleName,
      abilityName: abilityName,
      moduleName: moduleName
    };
    if (bounds !== undefined) {
      const options: StartOptions = {
        windowMode: WINDOW_MODE_FLOATING,
        windowLeft: Math.round(bounds.left),
        windowTop: Math.round(bounds.top),
        windowWidth: Math.round(bounds.width),
        windowHeight: Math.round(bounds.height)
      };
      try {
        await DesktopServices.context.startAbility(want, options);
        return;
      } catch (error) {
        hilog.warn(0x0000, 'DuoDesktop', 'floating launch rejected code=%{public}d, fallback to default window',
          (error as BusinessError).code || 0);
      }
    }
    await DesktopServices.context.startAbility(want);
  }

  static async loadIcon(iconId: number, bundleName: string, moduleName: string): Promise<string> {
    const context = DesktopServices.context;
    if (context === undefined || iconId <= 0) {
      return '';
    }
    try {
      const moduleContext = context.createModuleContext(bundleName, moduleName);
      const bytes = await moduleContext.resourceManager.getMediaContent(iconId);
      if (bytes.length === 0) {
        return '';
      }
      const mime = bytes[0] === 0xFF && bytes[1] === 0xD8
        ? 'image/jpeg'
        : (bytes[0] === 0x52 && bytes[1] === 0x49 && bytes[8] === 0x57 ? 'image/webp' : 'image/png');
      const encoded = new util.Base64Helper().encodeToStringSync(bytes);
      return `data:${mime};base64,${encoded}`;
    } catch (error) {
      return '';
    }
  }

  private static async readName(info: launcherBundleManager.LauncherAbilityInfo): Promise<string> {
    const fallback = info.applicationInfo.label || info.elementName.abilityName || info.elementName.bundleName;
    if (info.labelId <= 0 || DesktopServices.context === undefined) {
      return fallback;
    }
    try {
      const moduleContext = DesktopServices.context.createModuleContext(
        info.elementName.bundleName,
        info.elementName.moduleName
      );
      const value = await moduleContext.resourceManager.getString(info.labelId);
      return value.length > 0 ? value : fallback;
    } catch (error) {
      return fallback;
    }
  }
}
