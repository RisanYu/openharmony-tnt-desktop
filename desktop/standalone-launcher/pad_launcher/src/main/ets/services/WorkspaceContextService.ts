import fs from '@ohos.file.fs';
import util from '@ohos.util';
import { BusinessError } from '@ohos.base';

export type AgentPermissionMode = 'workspace' | 'full';

export interface AgentContextConfig {
  enabled: boolean;
  permissionMode: AgentPermissionMode;
  workspacePath: string;
}

export interface WorkspaceContext {
  status: string;
  log: string;
  readme: string;
  warnings: string[];
  truncated: boolean;
}

interface IndexEntry {
  path: string;
  size: number;
  mtimeSeconds: number;
  mtimeNanoseconds: number;
}

interface IndexScan {
  entries: IndexEntry[];
  trackedComplete: boolean;
}

const MAX_INDEX_BYTES = 64 * 1024 * 1024;
const MAX_STATUS_ENTRIES = 500;
const MAX_UNTRACKED_ENTRIES = 50;
const MAX_SCAN_ENTRIES = 2000;
const MAX_README_BYTES = 16 * 1024;
const SKIP_DIRECTORIES = [
  '.git', '.repo', '.work', '.ohpm', 'node_modules', 'out', 'build', 'dist',
  'signature', '__pycache__', '.idea', '.vscode'
];
const SECRET_PATTERN = /(api[_-]?key|access[_-]?token|auth(?:orization)?|password|passwd|secret|private[_-]?key|BEGIN [A-Z ]*PRIVATE KEY)/i;
const SENSITIVE_PATH_PATTERN = /(^|\/)(\.env(?:\..*)?|.*\.(?:pem|key|p12|pfx|jks)|id_rsa.*|credentials?(?:\..*)?|secrets?(?:\..*)?)$/i;

export class WorkspaceContextService {
  static async collect(config: AgentContextConfig): Promise<WorkspaceContext> {
    const context: WorkspaceContext = {
      status: '',
      log: '',
      readme: '',
      warnings: [],
      truncated: false
    };
    const root = WorkspaceContextService.normalizeRoot(config.workspacePath);
    if (!root) {
      context.status = '未设置默认工作区。';
      context.warnings.push('请在 AI 设置中填写或选择默认工作区。');
      return context;
    }
    try {
      WorkspaceContextService.assertNoSymlinks(root);
      const rootStat = fs.lstatSync(root);
      if (!rootStat.isDirectory()) {
        throw new Error('工作区必须是可直接访问的目录');
      }
    } catch (error) {
      context.status = '工作区不可访问。';
      context.warnings.push(`无法读取工作区：${WorkspaceContextService.errorMessage(error)}`);
      return context;
    }

    try {
      const gitDir = await WorkspaceContextService.findGitDirectory(root, config.permissionMode === 'full');
      if (!gitDir) {
        context.status = '当前工作区不是 Git 仓库。';
      } else {
        context.status = await WorkspaceContextService.readGitStatus(root, gitDir, context);
        context.log = WorkspaceContextService.readGitLog(gitDir);
      }
    } catch (error) {
      context.status = 'Git 上下文采集失败。';
      context.warnings.push(`Git 状态不可用：${WorkspaceContextService.errorMessage(error)}`);
    }

    try {
      const readme = WorkspaceContextService.findReadme(root);
      if (readme) {
        context.readme = WorkspaceContextService.redact(WorkspaceContextService.readText(readme, MAX_README_BYTES));
      } else {
        context.readme = '工作区根目录没有 README.md。';
      }
    } catch (error) {
      context.readme = 'README.md 不可读。';
      context.warnings.push(`README 不可用：${WorkspaceContextService.errorMessage(error)}`);
    }
    return context;
  }

  static toSystemPrompt(config: AgentContextConfig, context: WorkspaceContext): string {
    const permission = config.permissionMode === 'workspace' ? '仅默认工作区（只读）' : '完全访问（当前仅采集用户指定路径）';
    const sections = [
      `权限模式：${permission}`,
      `默认工作区：${config.workspacePath || '未设置'}`,
      '以下上下文由本机只读采集，可能不完整；不要臆造未显示的文件或 Git 状态。',
      '[git status]',
      context.status || '不可用',
      '[recent git log]',
      context.log || '不可用',
      '[README.md]',
      context.readme || '不可用'
    ];
    if (context.warnings.length > 0) {
      sections.push('[context warnings]', context.warnings.join('\n'));
    }
    if (context.truncated) {
      sections.push('[context notice]', '上下文已截断，请优先依据可见内容判断。');
    }
    return sections.join('\n');
  }

  private static normalizeRoot(path: string): string {
    const value = path.trim();
    if (!value) {
      return '';
    }
    if (value === '/') {
      return '/';
    }
    return value.replace(/\/+$/, '');
  }

  private static async findGitDirectory(root: string, allowParent: boolean): Promise<string> {
    let current = root;
    for (let depth = 0; depth < 8; depth++) {
      const candidate = WorkspaceContextService.join(current, '.git');
      try {
        fs.accessSync(candidate);
      } catch (error) {
        if (!allowParent || current.startsWith('file://') || current === '/') {
          break;
        }
        const separator = current.lastIndexOf('/');
        if (separator <= 0) {
          break;
        }
        current = current.slice(0, separator);
        continue;
      }
      WorkspaceContextService.assertNoSymlinks(candidate);
      const stat = fs.lstatSync(candidate);
      if (stat.isSymbolicLink()) {
        throw new Error('.git 不能是符号链接');
      }
      if (stat.isDirectory()) {
        return candidate;
      }
      if (stat.isFile()) {
        const pointer = WorkspaceContextService.readText(candidate, 4096).trim();
        const match = /^gitdir:\s*(.+)$/m.exec(pointer);
        if (!match) {
          throw new Error('.git 文件缺少 gitdir 指针');
        }
        const target = match[1].trim();
        const targetPath = target.startsWith('/') ? target : WorkspaceContextService.join(current, target);
        const resolvedTarget = WorkspaceContextService.normalizePath(targetPath);
        if (!allowParent && !WorkspaceContextService.isWithin(root, resolvedTarget)) {
          throw new Error('工作区模式不允许 .git 指向工作区外部');
        }
        WorkspaceContextService.assertNoSymlinks(resolvedTarget);
        const targetStat = fs.lstatSync(resolvedTarget);
        if (!targetStat.isDirectory()) {
          throw new Error('.git 指针必须指向目录');
        }
        return resolvedTarget;
      }
      if (!allowParent || current.startsWith('file://') || current === '/') {
        break;
      }
      const separator = current.lastIndexOf('/');
      if (separator <= 0) {
        break;
      }
      current = current.slice(0, separator);
    }
    return '';
  }

  private static async readGitStatus(root: string, gitDir: string, context: WorkspaceContext): Promise<string> {
    const indexPath = WorkspaceContextService.join(gitDir, 'index');
    const tracked = new Set<string>();
    const scan = WorkspaceContextService.readIndex(indexPath, context, tracked);
    const changes: string[] = [];
    for (let index = 0; index < scan.entries.length; index++) {
      const entry = scan.entries[index];
      if (SENSITIVE_PATH_PATTERN.test(entry.path)) {
        continue;
      }
      const filePath = WorkspaceContextService.join(root, entry.path);
      try {
        const stat = fs.lstatSync(filePath);
        if (stat.isSymbolicLink()) {
          changes.push(` M ${entry.path}`);
          continue;
        }
        const unchangedSize = stat.size === entry.size;
        const unchangedTime = Math.floor(stat.mtime) === entry.mtimeSeconds &&
          Math.floor((stat.mtime - Math.floor(stat.mtime)) * 1000000000) === entry.mtimeNanoseconds;
        if (!unchangedSize || !unchangedTime) {
          changes.push(` M ${entry.path}`);
        }
      } catch (error) {
        changes.push(` D ${entry.path}`);
      }
    }

    if (!scan.trackedComplete) {
      context.truncated = true;
      return `工作区扫描：Git index 不完整或超过读取上限，已检查 ${scan.entries.length} 个索引条目；未推断未跟踪文件。`;
    }
    const untracked = WorkspaceContextService.scanUntracked(root, tracked, context);
    if (changes.length === 0 && untracked.length === 0) {
      return `工作区扫描：干净（已检查 ${scan.entries.length} 个索引条目）。\n注意：这是沙箱内的只读扫描，不等同于原生 git status 的暂存区分析。`;
    }
    const lines = ['工作区扫描：'];
    lines.push(...changes.slice(0, 100));
    lines.push(...untracked.map((path) => `?? ${path}`));
    if (changes.length > 100) {
      context.truncated = true;
      lines.push(`…另有 ${changes.length - 100} 个已跟踪文件变化未显示`);
    }
    lines.push('注意：这是沙箱内的只读扫描，不等同于原生 git status 的暂存区分析。');
    return lines.join('\n');
  }

  private static readIndex(path: string, context: WorkspaceContext, tracked: Set<string>): IndexScan {
    let file: fs.File | undefined;
    try {
      WorkspaceContextService.assertNoSymlinks(path);
      const stat = fs.lstatSync(path);
      if (!stat.isFile()) {
        throw new Error('Git index 不是普通文件');
      }
      if (stat.size > MAX_INDEX_BYTES) {
        context.truncated = true;
        return { entries: [], trackedComplete: false };
      }
      file = fs.openSync(path, fs.OpenMode.READ_ONLY | fs.OpenMode.NOFOLLOW);
      const buffer = new ArrayBuffer(stat.size);
      const read = fs.readSync(file.fd, buffer);
      const bytes = new Uint8Array(buffer, 0, read);
      if (read < 12 || bytes[0] !== 0x44 || bytes[1] !== 0x49 || bytes[2] !== 0x43 || bytes[3] !== 0x43) {
        throw new Error('Git index 格式无效');
      }
      const view = new DataView(buffer, 0, read);
      const version = view.getUint32(4, false);
      const count = view.getUint32(8, false);
      if ((version !== 2 && version !== 3) || count > MAX_STATUS_ENTRIES) {
        context.truncated = true;
      }
      const decoder = util.TextDecoder.create('utf-8', { ignoreBOM: true });
      const entries: IndexEntry[] = [];
      let offset = 12;
      let trackedComplete = read === stat.size && count <= MAX_STATUS_ENTRIES;
      for (let index = 0; index < count; index++) {
        if (offset + 62 > bytes.length) {
          context.truncated = true;
          trackedComplete = false;
          break;
        }
        const mtimeSeconds = view.getUint32(offset + 8, false);
        const mtimeNanoseconds = view.getUint32(offset + 12, false);
        const size = view.getUint32(offset + 36, false);
        const flags = view.getUint16(offset + 60, false);
        offset += 62;
        let nameLength = flags & 0x0fff;
        if (nameLength === 0x0fff) {
          const start = offset;
          while (offset < bytes.length && bytes[offset] !== 0) {
            offset++;
          }
          nameLength = offset - start;
        }
        if (offset + nameLength >= bytes.length) {
          context.truncated = true;
          trackedComplete = false;
          break;
        }
        const nameBytes = bytes.subarray(offset, offset + nameLength);
        offset += nameLength;
        if (bytes[offset] !== 0) {
          throw new Error('Git index 文件名边界无效');
        }
        offset++;
        offset += (8 - ((offset - 12) % 8)) % 8;
        const entryPath = decoder.decode(nameBytes);
        tracked.add(entryPath);
        if (entries.length < MAX_STATUS_ENTRIES) {
          entries.push({
            path: entryPath,
            size: size,
            mtimeSeconds: mtimeSeconds,
            mtimeNanoseconds: mtimeNanoseconds
          });
        }
      }
      return { entries, trackedComplete };
    } finally {
      if (file) {
        fs.closeSync(file);
      }
    }
  }

  private static scanUntracked(root: string, tracked: Set<string>, context: WorkspaceContext): string[] {
    const result: string[] = [];
    let visited = 0;
    const walk = (directory: string, prefix: string, depth: number): void => {
      if (depth > 4 || visited >= MAX_SCAN_ENTRIES || result.length >= MAX_UNTRACKED_ENTRIES) {
        return;
      }
      const names = fs.listFileSync(directory).sort();
      for (const name of names) {
        if (visited >= MAX_SCAN_ENTRIES || result.length >= MAX_UNTRACKED_ENTRIES) {
          context.truncated = true;
          return;
        }
        visited++;
        const relative = prefix ? `${prefix}/${name}` : name;
        const path = WorkspaceContextService.join(directory, name);
        if (SENSITIVE_PATH_PATTERN.test(relative)) {
          continue;
        }
        let stat: fs.Stat;
        try {
          stat = fs.lstatSync(path);
        } catch (error) {
          continue;
        }
        if (stat.isSymbolicLink()) {
          continue;
        }
        if (stat.isDirectory()) {
          if (!SKIP_DIRECTORIES.includes(name)) {
            walk(path, relative, depth + 1);
          }
        } else if (!tracked.has(relative)) {
          result.push(relative);
        }
      }
    };
    walk(root, '', 0);
    if (visited >= MAX_SCAN_ENTRIES || result.length >= MAX_UNTRACKED_ENTRIES) {
      context.truncated = true;
    }
    return result;
  }

  private static readGitLog(gitDir: string): string {
    const logPath = WorkspaceContextService.join(gitDir, 'logs/HEAD');
    let text: string;
    try {
      text = WorkspaceContextService.readText(logPath, 64 * 1024);
    } catch (error) {
      return '没有可读的 HEAD reflog。';
    }
    const lines = text.trim().split(/\r?\n/).filter((line) => line.length > 0).slice(-8).reverse();
    if (lines.length === 0) {
      return '没有提交记录。';
    }
    return lines.map((line) => {
      const tab = line.indexOf('\t');
      const header = tab >= 0 ? line.slice(0, tab) : line;
      const message = tab >= 0 ? line.slice(tab + 1) : '';
      const parts = header.split(' ');
      const hash = parts[1] || '';
      return `${hash.slice(0, 10)} ${WorkspaceContextService.redact(message)}`.trim();
    }).join('\n') + '\n来源：.git/logs/HEAD reflog。';
  }

  private static findReadme(root: string): string {
    const names = fs.listFileSync(root);
    const preferred = ['README.md', 'readme.md', 'README.MD', 'README', 'README.txt'];
    for (const name of preferred) {
      if (names.includes(name)) {
        const path = WorkspaceContextService.join(root, name);
        const stat = fs.lstatSync(path);
        if (!stat.isSymbolicLink() && stat.isFile()) {
          return path;
        }
      }
    }
    return '';
  }

  private static readText(path: string, maxBytes: number): string {
    WorkspaceContextService.assertNoSymlinks(path);
    const pathStat = fs.lstatSync(path);
    if (!pathStat.isFile()) {
      throw new Error('拒绝读取非普通文件');
    }
    const length = Math.min(pathStat.size, maxBytes);
    if (length === 0) {
      return '';
    }
    const file = fs.openSync(path, fs.OpenMode.READ_ONLY | fs.OpenMode.NOFOLLOW);
    try {
      const buffer = new ArrayBuffer(length);
      const read = fs.readSync(file.fd, buffer);
      const bytes = new Uint8Array(buffer, 0, read);
      return util.TextDecoder.create('utf-8', { ignoreBOM: true }).decode(bytes);
    } finally {
      fs.closeSync(file);
    }
  }

  private static redact(text: string): string {
    let privateKeyBlock = false;
    return text.split(/\r?\n/).map((line) => {
      if (/-----BEGIN [A-Z ]*PRIVATE KEY-----/.test(line)) {
        privateKeyBlock = true;
        return '[REDACTED PRIVATE KEY BLOCK]';
      }
      if (/-----END [A-Z ]*PRIVATE KEY-----/.test(line)) {
        privateKeyBlock = false;
        return '[REDACTED PRIVATE KEY BLOCK]';
      }
      if (privateKeyBlock) {
        return '[REDACTED]';
      }
      if (!SECRET_PATTERN.test(line)) {
        return line;
      }
      return '[REDACTED]';
    }).join('\n');
  }

  private static join(root: string, child: string): string {
    if (root === '/') {
      return `/${child}`;
    }
    return `${root.replace(/\/$/, '')}/${child}`;
  }

  private static normalizePath(path: string): string {
    const localPath = path.startsWith('file://') ? path.slice('file://'.length) : path;
    const absolute = localPath.startsWith('/');
    const parts: string[] = [];
    for (const part of localPath.split('/')) {
      if (!part || part === '.') {
        continue;
      }
      if (part === '..') {
        if (parts.length > 0 && parts[parts.length - 1] !== '..') {
          parts.pop();
        } else if (!absolute) {
          parts.push(part);
        }
      } else {
        parts.push(part);
      }
    }
    const normalized = parts.join('/');
    return absolute ? `/${normalized}` : (normalized || '.');
  }

  private static assertNoSymlinks(path: string): void {
    const localPath = WorkspaceContextService.normalizePath(path);
    const absolute = localPath.startsWith('/');
    let current = absolute ? '' : '.';
    const parts = localPath.split('/').filter((part) => part.length > 0 && part !== '.');
    for (const part of parts) {
      current = current === '/' ? `/${part}` : `${current}/${part}`;
      const stat = fs.lstatSync(current);
      if (stat.isSymbolicLink()) {
        throw new Error(`拒绝访问符号链接：${current}`);
      }
    }
  }

  private static isWithin(root: string, target: string): boolean {
    const normalizedRoot = WorkspaceContextService.normalizePath(root);
    const normalizedTarget = WorkspaceContextService.normalizePath(target);
    return normalizedRoot === '/' || normalizedTarget === normalizedRoot || normalizedTarget.startsWith(`${normalizedRoot}/`);
  }

  private static errorMessage(error: BusinessError): string {
    return error.message || (error.code === undefined ? '未知错误' : `错误 ${error.code}`);
  }
}
