# iPhone Duo・foldable 対応の技術記録(ツール・ライブラリ・ネイティブ連携)

2026-12-29 作成。Flutter 製アプリを iPhone Duo と Android foldable に対応させたときの、開発ツール・ライブラリ・ネイティブ連携の記録。
次に別のアプリを Duo に対応させるときの手引きを兼ねる。

- 画面の配置、寸法、HIG への適合表、画面ごとの確認結果は [portrait-layout-design.md](portrait-layout-design.md) にある。ここでは繰り返さない。
- 通信経路の設計と実機で見つけた問題は [transport-design.md](transport-design.md)。
- 対応するコミット: `d1db23d`(縦画面・向き固定の解除)、`90ef53d`(ツール・ライブラリの更新、平らな Duo)、
  `382ef82`(半開き: 対局画面)、`c7bc288`(半開き: ほかの画面)。
- 本文の「確認済み」は 2026-12-29 に手元で動かすか、ソース・SDK を読んで確かめたこと。資料だけによるもの、推定、未確認はその旨を書く。
  Flutter の PR・issue の状態も同日時点。

## 1. 要点

1. **Flutter 3.50.4 で、Duo の「画面」には追加のコードなしで対応できる。** 内側・外側の画面サイズ、開閉、Split View、左右非対称の安全領域はすべて Flutter に届く。
   必要なのは、縦横比と安全領域で配置を決める画面側の作りだけ。
2. **「折り目」は iOS では届かない。** `MediaQuery.displayFeatures` は空のまま。Swift で `UIView.reservedRegions` を読み、同じ形で流し込んだ(§5)。
   Android は Flutter が埋めるので、配置側のコードは共通で済んだ。
3. **「バーの側面配置」は未対応。** Flutter に情報も部品も無く、HIG の書き方も推奨なので待つことにした(§7)。
4. 手間が大きかったのは Duo 固有の部分よりも**土台の更新**だった。Flutter 3.50 に合わせて、Android のビルドツールと JDK、CocoaPods、Material、SQLite、
   保守の止まったプラグイン 2 つに手を入れた(§3・§4)。

## 2. 版の一覧

| 項目 | 変更前 | 変更後 | 変えた理由 |
|---|---|---|---|
| Flutter / Dart | 3.47.9 / 3.13.7 | 3.50.4 / 3.14.4 | 計画時点で 3.50 系を対象に決めた。3.50.0 には Android の不具合があり、3.50.2 以上を使う(リリースノートによる) |
| Dart SDK 制約 | `^3.12.2` | `^3.14.0` | Flutter に合わせた。Dart 3.14 が原因の lint・エラーは無し |
| Xcode | 26.1 | 27.3(27C47) | Duo でネイティブの配置になるのは 27.1 以上の SDK でビルドした場合(Tech Talk 111461)。`reservedRegions` も iOS 27.1 SDK から |
| iOS Deployment Target | 15.0 | 15.0(変更なし) | Xcode 27.3 の SDK の下限が 15.0(`SDKSettings.plist` で確認) |
| iOS の依存管理 | CocoaPods + SPM の併用 | SPM のみ | Pods に残っていたのは `nearby_service` だけだった(§3.3) |
| Gradle | 9.1.0 | 9.5.0 | 3.50.4 の下限は 9.3.1 |
| Android Gradle Plugin | 9.0.1 | 9.3.1 | 下限は 9.1.1。10 以上は拒否される(公式ドキュメントによる) |
| Kotlin | 2.3.20 | 2.4.20 | 下限は 2.4.10 |
| Gradle を動かす JDK | 17 | 25 | 17 ではリリースビルドの lint が落ちる(§3.2) |
| compileSdk / targetSdk / minSdk | Flutter 任せ | Flutter 任せ(3.50.4 では 36 / 36 / 24) | — |

Gradle・AGP・Kotlin の「変更後」は、Flutter 3.50.4 が警告を出さなくなる版と一致する
(`packages/flutter_tools/gradle/src/main/kotlin/DependencyVersionChecker.kt` の `warn*Version`)。**次の更新でも、まずこのファイルの `error*` と `warn*` を見れば目標の版が決まる。**

## 3. ビルド環境の更新

### 3.1 進め方

- 先にリポジトリの複製で試し、何が落ちるかを洗い出してから本体に入れた。Android は「そのまま → 版だけ上げる → JDK を上げる → `builtInKotlin=true` → `newDsl=true`」と
  1 つずつ変えたので、どの変更がどのエラーに対応するかを切り分けられた。
- 更新の直前に、動いている状態をコミットした(`d1db23d`)。ただし git で戻るのはリポジトリの中身だけで、Xcode と Flutter 本体は別に残す必要がある。
- **Xcode 26.1 は消さずに残し、`xcode-select` も切り替えていない。** このプロジェクトのビルドだけ環境変数で 27.3 を使う。ほかのプロジェクトに影響しない。

  ```sh
  export DEVELOPER_DIR=/Applications/Xcode-27.3.0.app/Contents/Developer
  ```

- 落とし穴: `fvm use 3.50.4 --skip-pub-get` は、SDK 制約との不一致の確認で入力待ちになった。出力をパイプしていると止まったように見え、
  しかも `.fvmrc` だけ書き換わって `.fvm/flutter_sdk` は旧版のまま残った。`fvm use 3.50.4 --skip-pub-get --force </dev/null` で通る。

### 3.2 Android

| 起きたこと(確認済み) | 原因 | 対処 |
|---|---|---|
| `Your project's Gradle version (9.1.0) is lower than Flutter's minimum supported version of 9.3.1` | Flutter の版の検査 | `gradle-wrapper.properties` と `settings.gradle.kts` を §2 の版に上げる。`--android-skip-build-dependency-validation` での回避はしない |
| `:url_launcher_android:lintVitalAnalyzeRelease` が `NoSuchMethodError` で異常終了(`List.removeLast()`) | AGP 9.3.1 の lint が、JDK 17 に無い API を呼ぶ(`List.removeLast()` は Java 21 から) | Gradle を JDK 25 で動かす。21 でも通る見込みだが未確認。エラー文は lint の検査項目を切る方法を勧めてくるが、原因が違うので従わない |
| `Failed to apply plugin 'org.jetbrains.kotlin.android'`(`builtInKotlin=true` のとき) | AGP 9 は Kotlin を自分でコンパイルし、旧プラグインの適用を拒否する | 対応版のあるプラグインは更新(`bonsoir_android`、`wakelock_plus`)、無い 2 つは fork(§4.3) |
| `Unable to download toolchain matching the requirements ({languageVersion=25 ...})` | JDK 25 がこの Mac に無いか、Gradle の自動検出の対象外の場所にある | SDKMAN で入れる(下記) |

**JDK 25 の指定は「要求」と「場所」を分ける。**

- 要求はリポジトリに入れる。`android/gradle/gradle-daemon-jvm.properties` に `toolchainVersion=25` の 1 行。`JAVA_HOME` や `flutter config --jdk-dir` が 17 のままでも、Gradle のデーモンだけ 25 で動く。
- 場所はマシンごとに違うのでリポジトリに入れない。SDKMAN の JDK は Gradle が自動で見つける(`sdk install java 25.0.5.1+2-tem`、既定にするかは `n`)。
- 採らなかった案: `~/.gradle/gradle.properties` の `org.gradle.java.installations.paths` に Android Studio 同梱の JDK を指定する方法。動くことは確かめたが、Studio の更新で同梱の版が変わると止まる。
- 採らなかった案: `flutter config --jdk-dir` の変更。全プロジェクト共通の設定なので触らない。

**`gradle.properties` の 2 つのフラグは、消さずに `true` と明示する。** `android.builtInKotlin` の行が無いと、Flutter の migrator
(`disable_built_in_kotlin_migration.dart`)がビルド時に `false` を書き足す。`android.newDsl=true` も同じ形で明示した。

`builtInKotlin=false` のままでも警告付きでビルドはできた。それでも `true` にしたのは、旧プラグインを使うアプリは今後の Flutter でビルドできなくなる、と警告に書かれているため。

### 3.3 iOS: CocoaPods をやめて SPM だけにする

`Podfile.lock` に残っていた Pod は `nearby_service` だけで、ほかのプラグインはすでに SPM で入っていた。このプラグインに `Package.swift` を足せば(§4.3)CocoaPods ごと外せる。

1. `ios/` で `pod deintegrate`
2. `Podfile` と `Podfile.lock` を消す
3. `ios/Flutter/Debug.xcconfig` と `Release.xcconfig` から `#include? "Pods/..."` の行を消す
4. `Runner.xcworkspace/contents.xcworkspacedata` から `group:Pods/Pods.xcodeproj` の `FileRef` を消す
5. `project.pbxproj` に残った空の `Pods` グループを消す。**`pod deintegrate` は「痕跡なし」と表示するが、4 と 5 は残る**
6. `plutil -lint ios/Runner.xcodeproj/project.pbxproj` で構文を確かめ、シミュレータ用と実機用の両方をビルドする

2 か所の `Package.resolved` はビルド時に消えた。中身は `sqlite3_flutter_libs` が使っていた CSQLite の参照だけで、リモートの SPM パッケージが 1 つも無くなったため。

戻すときは `90ef53d` の `ios/` の差分を戻し、`nearby_service` を pub.dev の版にする。

### 3.4 UIScene

このプロジェクトは移行済みだったので作業は無かった(`SceneDelegate: FlutterSceneDelegate`、`AppDelegate: FlutterImplicitEngineDelegate`、`Info.plist` の `UIApplicationSceneManifest`)。
Flutter の移行ガイドによると、Xcode 27 の SDK でビルドしたアプリは UIScene に対応していないと起動しない(手元では未確認)。**古いテンプレートのアプリでは、ここが最初の作業になる。**

`UIApplicationSupportsMultipleScenes` は `false` のままで、Split View には問題なく入る(実機で確認)。

## 4. ライブラリの差し替え

### 4.1 Material → `material_ui`

3.50 で `package:flutter/material.dart` が非推奨になり、別パッケージに分かれた(analyze で 35 件の info)。import を `package:material_ui/material_ui.dart` に置き換えるだけで、
コードの変更は不要、テストも全件通った。非推奨なのでまだ動くが、量が少ないうちに移した。`flutter/widgets.dart` などは対象外。
一括置換は `sed` で行い、`dart format` をかけた(import の並びが変わるため)。

### 4.2 `sqlite3` 2.x + `sqlite3_flutter_libs` → `sqlite3` 3.x

`sqlite3_flutter_libs` は終了扱い(0.6.0+eol)で、3.x では `sqlite3` 自身が SQLite 本体を同梱する(iOS では `sqlite3.framework` として入る)。

- API の変更は `dispose()` → `close()`(非推奨の指摘 17 件)
- 組み込み方が変わるので、ビルドの成功だけでは足りない。実際の牌譜 DB(約 900MB)を使うテストと、Pixel 6 での DB の読み込みで確かめた

### 4.3 fork した 2 つのプラグイン

| | `nearby_service` 0.2.1 | `bluetooth_low_energy_android` 6.2.1 |
|---|---|---|
| 足りなかったもの | SPM(`Package.swift`)、built-in Kotlin | built-in Kotlin |
| 本家の状況 | 2025-09-22 から更新なし。該当する issue・PR も見当たらない | 修正 PR #166 が 2026-10-07 から未マージ |
| fork の内容 | `a3a33b4` Kotlin 設定、`a661f9e` SPM 対応。**処理のコードは変更なし** | PR #166 のコミット `1e06f82` をそのまま |
| ライセンス | BSD-3-Clause | MIT |
| fork をやめる条件 | 本家が両方に対応した版を出す。見込みは薄い | 本家が #166 を取り込んだ版を出す |

**SPM 対応の要領**(`nearby_service`):

- `darwin/Classes/` を `darwin/nearby_service/Sources/nearby_service/` に移し、`darwin/nearby_service/Package.swift` を置く
- `Package.swift` では `.package(name: "FlutterFramework", path: "../FlutterFramework")` に依存させる
- podspec の `source_files` も新しい場所に直し、CocoaPods でも使えるまま残す
- 最低版を iOS 13.0 / macOS 10.15 に上げる

**built-in Kotlin 対応の要領**: `apply plugin: "kotlin-android"` と `buildscript` の版の固定を消し、`kotlinOptions` を `kotlin { compilerOptions { jvmTarget = ... } }` に置き換える。

**fork にした理由。** 最初は `third_party/` への取り込みを考えたが、変更がビルド設定だけで小さく、本家との差分が git の履歴で見え、戻すときは参照を消すだけで済むので fork にした。
頻繁に中身を書き換えるなら取り込みの方が手間は少ない。

**参照の仕方**: `pubspec.yaml` の `dependency_overrides` で、ブランチ名ではなく**コミット番号**を指定する。fork の force push や削除をすると、過去の版がビルドできなくなる。
本家への PR は出していない。

### 4.4 向き固定の解除

Info.plist の `UISupportedInterfaceOrientations`、`SystemChrome.setPreferredOrientations`、Android の `android:screenOrientation` をすべて外した。

- iOS: Tech Talk 111461 によると、内側の画面は `UISupportedInterfaceOrientations` に従わず、`UIRequiresFullScreen` を指定しても開閉時のリサイズは起きる。横専用のまま Duo に対応するのは難しいと判断し、縦の配置を作った
- Android: `MainActivity` の `configChanges` に `screenSize|smallestScreenSize|screenLayout|density` が入っているので、開閉しても Activity は作り直されない。Flutter のテンプレートの既定値だが、削っているアプリでは対局のような状態が開閉で失われる

## 5. 折り目の位置を Flutter に渡す(iOS)

### 5.1 仕組み

```
UIView.reservedRegions(kind: .division)      iOS 27.1 以上
  ↓ ios/Runner/SceneDelegate.swift の FoldProbeView(layoutSubviews で読む)
FlutterEventChannel "mahjong_taku/fold"      [左, 上, 幅, 高さ](pt)。折り目が無ければ空の配列
  ↓ lib/ui/widgets/fold.dart の FoldFeatures(MaterialApp.builder で全画面にかける)
MediaQuery.displayFeatures に DisplayFeature(fold, postureHalfOpened) を足す
  ↓
配置側は halfOpenFoldOf / localFoldOf だけを見る(Android と共通)
```

設計上の判断:

- **Flutter 標準の `displayFeatures` に合わせた。** 独自の状態にすると、Flutter が対応したときに配置側まで直すことになる。合わせておけば橋渡しを消すだけで済み、
  `showDialog` などが使う `DisplayFeatureSubScreen` も折り目の片側に寄せる。
- **半開きのときだけ渡す。** `reservedRegions(kind:)` は既定で有効な領域だけを返し、完全に開くと折り目は無効になる(`.includeInactive` を付けると無効なものも返る)。
  `DisplayFeatureSubScreen` は幅のある折り目を姿勢に関係なく避けるので、平らなときの 40pt の折り目まで渡すと、開いた状態でもダイアログが片側に寄ってしまう。
- **監視のコードは要らない。** `layoutSubviews` の中で読んだ領域は UIKit が追跡し、変わると `layoutSubviews` を呼び直す。ヒンジ角度を購読する必要はない。
- **透明なビューを重ねる方式にした。** `FlutterViewController` を継承せずに済み、消すのも簡単。`isUserInteractionEnabled = false` で操作は素通りし、大きさは Flutter のビューと同じなので座標の変換も要らない。
- **iOS 27.1 未満では、何も送らない受け口を登録する。** 登録しないと、Dart 側の購読で `MissingPluginException` が報告される。
- **Flutter が折り目を渡してきたら、そちらを優先する。** 橋渡しを消し忘れたまま Flutter を更新しても二重にならない。

Dart 側の注意点:

- Android は**幅 0 の折り目**を渡すことがある。配置側で最低 40pt(Duo の折り目の幅)に広げる(`minFoldGap`)。
- `SafeArea` の内側では `MediaQuery.padding` が 0 になっているので、折り目を領域の座標に直すときは `View.of(context)` から読む(`localFoldOf`)。
- 折り目の向きは縦横比から決めつけず、折り目の矩形の縦横で判定する(`isVerticalFold`)。縦長の画面に縦の折り目が通る端末がある。
- テストで `EventChannel` を模すとき、`MockStreamHandler.inline(onListen: (_, e) => send = e.success)` と書くと代入の値が戻り値になり `PlatformException` になる。`{ }` で囲む。

### 5.2 採らなかった方法

| 方法 | 採らなかった理由 |
|---|---|
| Flutter の PR #193025 を待つ | 未マージで時期が読めない。HIG は半開きで重要な要素を折り目から離すよう求めており、守る方針にした |
| pub パッケージ `foldable`(PR #193025 の作者)、`nitro_fold_duo` | 必要なのは矩形 1 つで、Swift は 100 行に満たない。後で消す前提の部分に依存を増やさない。中身とライセンスは調べていない |
| UIKit の旧 API | iOS 27.0 で非推奨。SDK の注記が `reservedRegions(kind:)` の `.division` を案内している |

### 5.3 PR #193025 が stable に入ったら

1. `SceneDelegate.swift` の `installFoldProbe`・`FoldProbeView`・`NoFoldStreamHandler` を消す(クラスは空の `FlutterSceneDelegate` の継承に戻る)
2. `FoldFeatures` の EventChannel の部分を消す。`FAKE_FOLD`(§6.3)を残すかはそのとき決める
3. 平らなときのダイアログの位置を確かめる。PR は平らな折り目も `postureFlat` で渡し、新しい `DisplayFeature.isActive` で避けるかどうかを分ける設計になっている。
   このアプリの `halfOpenFoldOf` は半開きしか見ないので、配置側は影響を受けない見込み(未確認)

## 6. 検証のしかた

### 6.1 iPhone Duo のシミュレータ

- **開閉は Device Hub で操作する**(`Xcode-27.3.0.app/Contents/Applications/DeviceHub.app`)。`simctl` で開く方法は見つからなかった。
- 画面が 2 つあるので、撮影では番号を指定する。`xcrun simctl io <UDID> screenshot --display=1 out.png` が外側(1398×2034px)、`--display=3` が内側(2853×2007px)。
- 画面サイズ: 外側 466×678pt、内側 951×669pt(横長のとき)、3 倍。折り目は幅 40pt で、中央を通る。
- BLE はシミュレータで動かない。Multipeer(近距離)はシミュレータ同士で動く。

### 6.2 iPhone Duo の実機

Xcode を開かず、コマンドだけで入れた。

```sh
fvm flutter build ios --release --config-only
xcodebuild -workspace ios/Runner.xcworkspace -scheme Runner -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath <出力先> build
xcrun devicectl device install app --device <UDID> <出力先>/Build/Products/Release-iphoneos/Runner.app
```

- 実機でしか分からなかったこと: **外側の画面(縦)は左の安全領域が 0 で、左端の牌が本体の縁に指が当たって押せない。** シミュレータでは正しく見えていた。
- Flutter の issue #195401 に、**開いたままアプリを新しく起動すると真っ白になる**不具合の報告がある(修正の PR #196271 は未マージ)。このアプリの実機では起きなかったが、
  エンジンをあらかじめ起動しておく構成での報告があるので、add-to-app などでは必ず確かめる。

### 6.3 折り目の無い端末・テスト

- `--dart-define=FAKE_FOLD=true` で、どの端末でも中央に 40pt の半開きの折り目があるものとして表示する。配置の試作は実機より先にこれで進めた。
- 回帰はテストで守る。`test/fold_test.dart` は両方の向きで 1 局を通し、牌・中央パネル・ボタンの矩形が折り目と重ならないことを確かめる。
  `test/fold_screens_test.dart` は対局以外の画面と、折ったときの入力中の文字・フォーカスの維持。

### 6.4 Android のエミュレータ

折り目は Flutter が `displayFeatures` に入れるので、Duo 用に作った配置がそのまま動いた。確認は Android 16(API 36)のエミュレータのみ。

```sh
avdmanager create avd -n mahjong_fold -k "system-images;android-36;google_apis_playstore;arm64-v8a" -d pixel_9_pro_fold
adb emu sensor set hinge-angle0 90        # 半開き。180 で平ら、0 で閉じる
adb shell cmd device_state print-state
adb shell dumpsys SurfaceFlinger --display-id   # 画面が 2 つある機種は、撮影に ID が要る
adb shell screencap -p -d <ID> /sdcard/c.png
```

- `6.7in Foldable`(フリップ型)は、ヒンジを 90 度にしてもアプリには「平ら」と届く。システムイメージ側の対応表のずれで、`adb shell cmd device_state state 1` で半開きになる。
  **配置が変わらないとき、アプリを疑う前に端末が何を伝えているかを見る。**
- `pixel_9_pro_fold` は、試した方法(`user-rotation lock`、加速度センサー、`emu rotate`)では回転しなかった。

## 7. 対応しなかったこと

| 項目 | 理由 | 見直す条件 |
|---|---|---|
| バー(`AppBar`)の側面配置 | Flutter はバーを置く側を渡さず(PR #197207、未マージ)、部品側の対応も未着手(issue #198188)。自作すると、Swift の橋渡しと縦のバーの両方を後で捨てる可能性が高い。HIG の書き方も推奨。対象は `AppBar` を使う 7 か所 | PR #197207 が stable に入る。ただし入っても `AppBar` は自動では動かず、縦のバーは自作になる |
| MultipeerConnectivity の置き換え | iOS 27.0 で非推奨になり、Network framework が案内されている。まだ動くので、既存の経路はビルドできなくなるまで残す方針 | SDK から消える、または動かなくなる |
| `reservedRegions` の `.occlusion`(カメラ)の利用 | カメラは安全領域の余白で避けられており、困っていない | 安全領域の外に操作部品を置くとき |
| Duo の 2 画面同時表示・複数シーン(Tech Talk 111464) | このアプリに使いみちが無い。HIG の要件としても見つからなかった | — |
| Android foldable の追加検証(実機、分割画面、`pixel_9_pro_fold` の回転) | 実機が無い。2026-12-29 にいったん完了と判断した | 実機が手に入る |
| Dart 3.14 の新しい書き方への書き換え | 動作に影響しない。使っている lint は `flutter_lints` の標準だけ | 必要になったとき |
| App Store の提出要件(Duo のスクリーンショット必須化など) | ストアに公開しない | — |

## 8. 現状の問題点と、待っているもの

| 種別 | 内容 | 影響・動き方 |
|---|---|---|
| Flutter 待ち | PR #193025(iOS の `displayFeatures`) | 入ったら §5.3。入らなくても困らない |
| Flutter 待ち | PR #197207、issue #198188(側面のバー) | HIG の項目のうち、残っているのはこれだけ |
| Flutter 待ち | issue #195401 / PR #196271(開いたまま起動すると真っ白) | このアプリでは未発生。起きたら、閉じて起動してから開く |
| 保守のリスク | `nearby_service` は本家の更新が止まり、土台の MultipeerConnectivity も非推奨 | 近距離は 3 経路のうちの 1 つで、消えても Wi-Fi と BLE が残る |
| 保守のリスク | fork 2 つは自分で追従する必要がある | Flutter や AGP を上げるたびに、本家の対応状況と fork のビルドを確認する |
| ビルドの前提 | JDK 25 が無い環境では Android をビルドできない | README の開発環境に記載 |
| 未確認 | 近距離(fork した `nearby_service`)の iPhone 実機同士・Android 実機同士 | iOS はシミュレータ同士で接続と再参加を確認。Swift と Kotlin の処理は変えていない |
| 未確認 | Split View で分割の比率を変えたとき | 縦横比で決まるので崩れない見込み |

## 9. 別のアプリに適用するときの順番

1. **現状を調べる。** UIScene に移行済みか、向きを固定しているか、`Podfile.lock` に何が残っているか、`kotlin-android` を適用しているプラグインはどれか、
   画面サイズを向きや端末名で決めている箇所があるか
2. **旧版のまま、縦横比で決まる配置にする。** ここは Duo の実機も新しい Xcode も要らない。通常の端末の縦横と、サイズを変えるテストで進められる
3. **戻れる地点を作る。** コミットし、旧 Xcode と旧 Flutter を残す
4. **複製で更新を試す。** Flutter → パッケージ → Gradle・AGP・Kotlin・JDK → CocoaPods の順に 1 つずつ変える。目標の版は `DependencyVersionChecker.kt` から決める
5. **更新で触ったプラグインを実機で通す。** 今回は DB、通信、画面のスリープ防止。ビルドとテストが通っても、ネイティブの組み込み方が変わったものは動かして確かめる
6. **Duo の実機で、折り目以外を確かめる。** 閉・開、縦・横、Split View、開いたままの起動、端の操作部品が指で押せるか
7. **半開きに対応する。** `FAKE_FOLD` に相当する仕組みで試作し、テストを書いてから、Swift の橋渡し(§5)をつなぐ。
   着手する前に PR #193025 を見る。入っていれば橋渡しは要らない
8. **Android のエミュレータで同じ配置を確かめる**(§6.4)

`fold.dart` と `SceneDelegate.swift` の折り目の部分は、チャンネル名を変えればそのまま流用できる(`isVerticalFold` と `isPortraitSize` だけ `table_layout.dart` にある)。

## 出典

- Apple Tech Talk [111461「Prepare your app for iPhone Duo」](https://developer.apple.com/videos/play/tech-talks/111461/)、[111464「Leverage multiple displays and scenes on iPhone Duo」](https://developer.apple.com/videos/play/tech-talks/111464/)
- Apple [HIG「Designing for iPhone Duo」](https://developer.apple.com/design/human-interface-guidelines/designing-for-iphone-duo)(2026-09-09 版)、
  [UIKit `UIView.ReservedRegion.isActive`](https://developer.apple.com/documentation/uikit/uiview/reservedregion/isactive)、[UIKit の自動監視](https://developer.apple.com/documentation/uikit/automatic-observation-tracking)
- iOS 27.3 SDK: `UIKit.swiftinterface`(`ReservedRegion`)、`MultipeerConnectivity` のヘッダ(非推奨の注記)、`SDKSettings.plist`
- Flutter: [3.50.0 リリースノート](https://docs.flutter.dev/release/release-notes/release-notes-3.50.0)、[UIScene への移行](https://docs.flutter.dev/release/breaking-changes/uiscenedelegate)、
  [Android ビルドツールの下限](https://docs.flutter.dev/release/breaking-changes/android-build-tool-minimum-versions)、[material_ui と cupertino_ui](https://docs.flutter.dev/release/breaking-changes/material-ui-and-cupertino-ui)、
  [built-in Kotlin への移行(プラグイン作者向け)](https://docs.flutter.dev/release/breaking-changes/migrate-to-built-in-kotlin/for-plugin-authors)
- Flutter の PR・issue: [#193025](https://github.com/flutter/flutter/pull/193025)、[#197207](https://github.com/flutter/flutter/pull/197207)、[#198188](https://github.com/flutter/flutter/issues/198188)、
  [#195401](https://github.com/flutter/flutter/issues/195401)、[#196271](https://github.com/flutter/flutter/pull/196271)
- Gradle 9.5.0: [デーモンの JVM の指定](https://docs.gradle.org/9.5.0/userguide/gradle_daemon.html#sec:daemon_jvm_criteria)、[JDK の場所の指定](https://docs.gradle.org/9.5.0/userguide/toolchains.html#sec:custom_loc)
- fork: [daisuke7/nearby_service](https://github.com/daisuke7/nearby_service)、[daisuke7/bluetooth_low_energy](https://github.com/daisuke7/bluetooth_low_energy)
