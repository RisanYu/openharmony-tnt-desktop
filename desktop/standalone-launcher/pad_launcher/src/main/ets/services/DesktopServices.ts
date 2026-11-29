import common from '@ohos.app.ability.common';
import launcherBundleManager from '@ohos.bundle.launcherBundleManager';
import util from '@ohos.util';
import { BusinessError } from '@ohos.base';

const CURRENT_USER_ID = -2;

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
    return result;
  }

  static async launch(bundleName: string, abilityName: string, moduleName: string): Promise<void> {
    if (DesktopServices.context === undefined) {
      throw new Error('Launcher context unavailable');
    }
    await DesktopServices.context.startAbility({
      bundleName: bundleName,
      abilityName: abilityName,
      moduleName: moduleName
    });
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
