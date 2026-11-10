import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile, mkdtemp, writeFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { execFileSync } from 'node:child_process';

const root = process.env.LEAFHOUR_LOCALIZATION_TEST_ROOT || path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const appResources = path.join(root, 'apps/ios/Leafhour/Resources');
async function strings(file) {
  const text = await readFile(file, 'utf8');
  const rows = text.split('\n').filter(line => line.startsWith('"')).map(line => {
    const match = line.match(/^("(?:[^"\\]|\\.)*") = ("(?:[^"\\]|\\.)*");$/);
    assert.ok(match, `Invalid strings entry: ${file}: ${line}`);
    return [JSON.parse(match[1]), JSON.parse(match[2])];
  });
  assert.equal(new Set(rows.map(([key]) => key)).size, rows.length, `Duplicate key in ${file}`);
  return new Map(rows);
}

for (const locale of ['en', 'ja', 'zh-Hans']) {
  test(`${locale} covers reading, listening, recovery and system permission copy`, async () => {
    const table = await strings(path.join(appResources, `${locale}.lproj/Localizable.strings`));
    for (const key of ['我的书房', '阅读风格', '目录', '声音与语速', '继续上次朗读', '重试保存', '登录', '界面语言', '阅读前导', '正在下载《{0}》…']) {
      assert.ok(table.get(key), `Missing workflow copy: ${key}`);
      if (locale !== 'zh-Hans') assert.notEqual(table.get(key), key, `Untranslated workflow copy: ${key}`);
    }
    const original = await strings(path.join(appResources, 'zh-Hans.lproj/Localizable.strings'));
    assert.deepEqual([...table.keys()].sort(), [...original.keys()].sort());
    for (const [key, value] of table) {
      assert.deepEqual([...new Set(value.match(/\{\d+\}/g) || [])].sort(), [...new Set(key.match(/\{\d+\}/g) || [])].sort(), `Changed interpolation fields: ${key}`);
    }
    const permissions = await strings(path.join(appResources, `${locale}.lproj/InfoPlist.strings`));
    for (const key of ['NSPhotoLibraryAddUsageDescription', 'NSMicrophoneUsageDescription', 'NSSpeechRecognitionUsageDescription']) assert.ok(permissions.get(key), key);
    const widget = await strings(path.join(root, `apps/ios/ListeningWidget/Resources/${locale}.lproj/Localizable.strings`));
    for (const key of ['准备声音', '听书中', '已暂停', '继续朗读', '暂停朗读', '结束朗读']) assert.ok(widget.get(key), key);
  });
}

test('Foundation resolves and persists language while keeping interpolated private content opaque', { skip: process.platform !== 'darwin' }, async () => {
  const directory = await mkdtemp(path.join(tmpdir(), 'leafhour-interface-language-'));
  try {
    const driver = path.join(directory, 'LanguageChecks.swift');
    await writeFile(driver, `import Foundation
@main enum LanguageChecks {
 static func main() {
  func expect(_ value: Bool, _ message: String) { if !value { fatalError(message) } }
  expect(InterfaceLanguage.resolve(selection: "system", preferred: ["ja-JP", "en-US"]) == .japanese, "Japanese system language")
  expect(InterfaceLanguage.resolve(selection: "system", preferred: ["zh-Hant-TW"]) == .chinese, "Chinese system language")
  expect(InterfaceLanguage.resolve(selection: "system", preferred: ["fr-FR", "en-US"]) == .english, "Supported fallback")
  expect(InterfaceLanguage.resolve(selection: "invalid", preferred: ["fr-FR"]) == .english, "Unknown language fallback")
  expect(InterfaceLanguage.resolve(selection: "ja", preferred: ["en-US"]) == .japanese, "Explicit choice")
  let voiceLanguage = "ja-JP"
  expect(InterfaceLanguage.japanese.locale.localizedString(forIdentifier: voiceLanguage)?.contains("日本語") == true, "Japanese voice name follows app language")
  expect(InterfaceLanguage.english.locale.localizedString(forIdentifier: voiceLanguage) == "Japanese (Japan)", "English voice name follows app language")
  expect(voiceLanguage == "ja-JP", "Voice language identifier stays unchanged")
  let suite = "LeafhourInterfaceTests." + UUID().uuidString
  let defaults = UserDefaults(suiteName: suite)!
  defer { defaults.removePersistentDomain(forName: suite) }
  defaults.set(["zh-Hans"], forKey: "AppleLanguages")
  defaults.set("fr", forKey: "book.target-language")
  InterfaceLanguage.saveSelection("ja", defaults: defaults)
  expect(InterfaceLanguage.current(defaults: UserDefaults(suiteName: suite)!, preferred: ["en-US"]) == .japanese, "Persisted language")
  expect(defaults.stringArray(forKey: "AppleLanguages") == ["zh-Hans"], "Must not rewrite system language")
  expect(defaults.string(forKey: "book.target-language") == "fr", "Must not rewrite book settings")
  InterfaceLanguage.saveSelection("system", defaults: defaults)
  expect(InterfaceLanguage.current(defaults: defaults, preferred: ["en-US"]) == .english, "Return to system")
  let bundle = Bundle(path: CommandLine.arguments[1])!
  expect(InterfaceCopy.text("目录", language: .english, bundle: bundle) == "Contents", "English bundle lookup")
  expect(InterfaceCopy.text("目录", language: .japanese, bundle: bundle) == "目次", "Japanese bundle lookup")
  expect(InterfaceCopy.text("目录", language: .chinese, bundle: bundle) == "目录", "Chinese bundle lookup")
  let chapterOrdinal: InterfaceText = "第 \\(2) 章"
  let pageOrdinal: InterfaceText = "第 \\(2) 页"
  let chapterOverview: InterfaceText = "第 \\(1) 章，共 \\(13) 章"
  let pageOverview: InterfaceText = "第 \\(1) 页，共 \\(13) 页"
  expect(InterfaceCopy.text(chapterOrdinal, language: .english, bundle: bundle) == "Chapter 2", "Chapter ordinal is not a quantity")
  expect(InterfaceCopy.text(chapterOrdinal, language: .japanese, bundle: bundle) == "第2章", "Japanese chapter ordinal")
  expect(InterfaceCopy.text(pageOrdinal, language: .english, bundle: bundle) == "Page 2", "PDF page ordinal")
  expect(InterfaceCopy.text(pageOrdinal, language: .japanese, bundle: bundle) == "2ページ", "Japanese PDF page ordinal")
  expect(InterfaceCopy.text(chapterOverview, language: .english, bundle: bundle) == "Chapter 1 of 13", "Current chapter overview")
  expect(InterfaceCopy.text(pageOverview, language: .english, bundle: bundle) == "Page 1 of 13", "Current PDF page overview")
  expect(InterfaceCopy.text("章", language: .english, bundle: bundle) == "chapters", "Chapter quantity unit stays plural")
  expect(InterfaceCopy.text("页", language: .english, bundle: bundle) == "pages", "Page quantity unit stays plural")
  let title = "我的书房 {1} 日本語 100%"
  let message: InterfaceText = "正在下载《\\(title)》…"
  expect(InterfaceCopy.text(message, language: .english, bundle: bundle) == "Downloading “" + title + "”…", "Opaque user title")
  let pair: InterfaceText = "\\(title) + \\("secret")"
  expect(pair.render(template: "{0} / {1} / {0}") == title + " / secret / " + title, "Single-pass reordered interpolation")
  expect(InterfaceCopy.text("unregistered content 日本語", language: .english, bundle: bundle) == "unregistered content 日本語", "Unknown content unchanged")
  print("Interface language and content isolation checks passed")
 }
}
`);
    const executable = path.join(directory, 'language-checks');
    execFileSync('swiftc', [path.join(root, 'apps/ios/LeafhourCore/Sources/LeafhourCore/InterfaceLanguage.swift'), driver, '-o', executable], { timeout: 60_000, stdio: 'pipe' });
    const output = execFileSync(executable, [appResources], { timeout: 10_000, encoding: 'utf8' });
    assert.match(output, /content isolation checks passed/);
  } finally { await rm(directory, { recursive: true, force: true }); }
});

test('embedded web tools pass explicit language with the exact selected source and safe origin', { skip: process.platform !== 'darwin' }, async () => {
  const directory = await mkdtemp(path.join(tmpdir(), 'leafhour-web-language-'));
  try {
    const source = await readFile(path.join(root, 'apps/ios/Leafhour/ReaderWebTools.swift'), 'utf8');
    const policy = source.slice(source.indexOf('enum ReaderWebNavigation'), source.indexOf('/// The web\'s extra tools'));
    const policyFile = path.join(directory, 'WebPolicy.swift');
    await writeFile(policyFile, `import Foundation
struct CloudCredential { var account: Account; var token: String; struct Account { var id: String } }
struct CloudBookIdentity { var ownerID: String }
${policy}`);
    const driver = path.join(directory, 'WebChecks.swift');
    await writeFile(driver, `import Foundation
@main enum WebChecks {
 static func main() {
  let origin = URL(string: "https://leafhour.com/ignored?ui=other#ignored")!
  for language in InterfaceLanguage.allCases {
   let url = ReaderWebPolicy.initialURL(origin: origin, bookID: "private 日本語 &ui=other", passageID: "p?book=other", language: language)!
   let items = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
   assert(ReaderWebPolicy.sameOrigin(url, origin))
   assert(url.path == "/read" && url.fragment == nil)
   assert(items.count == 3)
   assert(items.first { $0.name == "book" }!.value == "private 日本語 &ui=other")
   assert(items.first { $0.name == "passage" }!.value == "p?book=other")
   assert(items.first { $0.name == "ui" }!.value == language.rawValue)
  }
  assert(ReaderWebPolicy.initialURL(origin: URL(string: "http://leafhour.com")!, bookID: "one", passageID: nil) == nil)
  assert(ReaderWebPolicy.initialURL(origin: URL(string: "https://user:secret@leafhour.com")!, bookID: "one", passageID: nil) == nil)
  print("Explicit language, source identity and safe origin checks passed")
 }
}`);
    const executable = path.join(directory, 'web-checks');
    execFileSync('swiftc', [path.join(root, 'apps/ios/LeafhourCore/Sources/LeafhourCore/InterfaceLanguage.swift'), policyFile, driver, '-o', executable], { timeout: 60_000, stdio: 'pipe' });
    assert.match(execFileSync(executable, { timeout: 10_000, encoding: 'utf8' }), /safe origin checks passed/);
  } finally { await rm(directory, { recursive: true, force: true }); }
});
