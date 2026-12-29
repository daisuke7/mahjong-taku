# 麻雀卓 開発ルール

Flutter製4人打ちリーチ麻雀(Mリーグルール・横画面と縦画面の両対応)。対戦(GameEngine)・
牌譜ビューア(ReplaySession)・手動牌譜記録(RecordEngine)の3系統がある。

## 1. Mリーグルール絶対

- 本アプリは**Mリーグルール専用**。ルールから逸脱する実装・提案は**常に拒否する**。
  実装前にMリーグ公式規定(m-league.jp/about に全文)との整合を確認し、
  逸脱の疑いがあれば指摘して止める。
- Mリーグに**存在しない**もの(実装してはならない):
  - 途中流局(公式「いかなる場合でも、局の途中で流局はしない」。九種九牌等なし)
  - **ダブロン・トリプルロン**(公式「アガリ者は一局に1人とする」=**頭ハネ**。
    複数のロン宣言は放銃者の下家→対面→上家の順で最初の1人のみ成立)
  - 西入・**アガリやめ・テンパイやめ**(第12条-2「連荘は親のアガリと聴牌宣言を
    行った時とする」= 南4局でも親がアガリ/聴牌なら連荘は**強制**。親が流れたら終了)
  - 流し満貫、トビ終了(マイナスでも最終局まで続行)
  - 1000点未満のリーチ禁止(=持ち点に関わらずリーチ可能)
- Mリーグに**存在する**もの(省略してはならない): 切り上げ満貫、
  責任払い(包: ツモ=全額、別の放銃者がいれば折半)、カンドラ即めくり・カン裏、
  天和・地和、リーチ後の暗槓制限(面子構成が変わらない場合のみ可)、
  海底牌を摸した者のリーチ禁止、赤5各色1枚。
- **反則(チョンボ・空行為・ノーテンリーチ等)はアプリでは起こせない設計**にする。
  罰則を実装するのではなく、UIとエンジンがその状態を作らない
  (例: リーチは候補牌のタップで宣言と打牌が一体。発声後の取り消しという局面が無い)。
  レビュー区分では ⚪「問題なし(発生し得ない)」に当たる。
- 迷ったら対戦エンジン(GameEngine)の挙動が基準(ルールレビュー済み)。
  それでも曖昧なら公式規定を確認し、なお不明ならユーザーに確認する。
  **このCLAUDE.md自体のルール記述も公式規定と突き合わせてから変更する。**
- **ルールに触れる新規実装・変更をしたら、`review-m-league-rules` スキルで
  条文と突き合わせるレビューを必ず実施する**(`.claude/skills/review-m-league-rules/`)。
  条文の所在・要旨集 `reference/rule-quotes.md` を起点に、原典(m-league.jp/about)で
  改定有無を確認してから使う。レビュー結果は docs/mleague-rule-review.md に残す
  (条文引用が多いため .gitignore で公開対象外。手元にだけ置く)。
  注意: 原文の翻数は、点数計算の表記(満貫の条件など)だけが場ゾロ込み(+2翻)で、
  第9章の役一覧は含まない・「記載なし」と結論する前に条番号指定で引き直す(詳細はスキルの「落とし穴」参照)。

## 2. 純粋関数の共有(バグ混入防止)

対戦エンジン・記録エンジン・UIで同じ意味を持つ計算は、必ず共有モジュールの
**純粋関数**として1箇所に置く。**同じ計算を2箇所に書かない(逐語コピーも禁止)**。
過去に重複実装が原因でMリーグ逸脱(海底×嶺上の複合・天和地和の欠落・パオの
片側欠落など)が実際に起きた。

| 計算 | 置き場所 |
|---|---|
| 役・符(状況フラグは `buildWinContext` に一元化)・**役の表示順**(`orderYakuForDisplay`: 立直/ツモ/タンヤオ/ピンフ固定→翻数順→ドラ末尾 赤/表/裏)・ドラ枚数 `countDora`(赤込みは `doraAndRedCount`)・役牌の翻数 `yakuhaiHan` | `engine/yaku.dart` |
| 点数移動(ツモ分配/ロン/供託/本場/包)・ノーテン罰符・カン条件・包の成立 `paoMarks`(四槓子を含む)・責任払いの名称 | `engine/payout.dart` |
| 点数表(基本点 `basePointsOf`・切り上げ `ceil100`・名称 `limitLabelOf`/`yakumanLabel`・(翻,符)の存在 `isValidHanFu`)・支払い(和了 `calcPayment`、基本点から `paymentFromBase`)・開始時の持ち点 `mleagueStartScore`(4人の合計 `mleagueTotalScore`)・点数表にある支払いか `isScoreTablePayment`・順位付け `rankSeatsByScore`(同点は起家順。成績表の並びは `GameStats.ranking`)・順位精算 | `engine/score.dart` |
| シャンテン(七対子 `chiitoiShanten`・国士 `kokushiShanten` を含む)・待ち・和了形・リーチ後の暗槓の可否 `riichiAnkanAllowed`・捨て牌フリテン `isDiscardFuriten` | `engine/hand.dart` |
| 鳴き候補(チー形 `allChiForms`/`chiTileOptions`・ポン晒し `ponExposeOptions`・届いた晒し牌の照合 `isPonExpose`。切れる牌が残らないチーは `chiTileOptions` が候補に出さない) | `engine/call_options.dart` |
| 喰い替え禁止(切る牌を勧める関数には `forbidden` で渡す。反則になる牌を勧めない) | `engine/kuikae.dart` |
| 役の翻数 `yakuHanTable`/`yakuHanOf`(門前・副露。点数計算とアドバイスで共用)・平和の形 `isPinfuWin` | `engine/yaku.dart` |
| 門前の判定 `isMenzenWith`・加槓で加えた牌 `Meld.addedTile` と元のポン `ponTiles` | `engine/meld.dart` |
| 牌譜イベントの JSON(ドラ表示 `doraIndicatorEvent`・和了 `agariEvent`・流局 `ryukyokuEvent`・試合結果 `gameResultsJson`)・役満を含む牌譜の翻数 `WinScore.recordHan`(`yaku.dart`) | `engine/paifu_record.dart` |
| CPU を席に着ける(顔文字の送信口も配線)`seatCpu` | `engine/ai.dart` |
| 局の開始時の点数 `kyokuStartScores`・和了牌の読み取り `PaifuEvent.winningTileValue` | `paifu/paifu_db.dart` |
| ゴーストの早送りが突入点に追いついたか `ghostCaughtUp` | `paifu/ghost.dart` |
| アプリの一言説明 `Features.tagline`(Web は別文) | `lib/features.dart` |
| 対局の中断の案内 `suspendConfirmText`・`suspendedHostText`(Web は別文) | `ui/suspend_screen.dart` |
| 点数・ポイントの増減の色 `signColor`(ポイントは 0.1 単位に丸めてから判定) | `ui/widgets/result_overlay.dart` |
| 大きなボタン `MenuButton`(アイコンは省略可) | `ui/widgets/menu_button.dart` |
| 現物・スジなどの安全度・見えている牌からの残り枚数 `remainingOf`(鳴かれた牌は副露の側だけで数える) | `engine/safety.dart` |
| 打牌後のシャンテンと受け入れ `ukeireAfterDiscard`(合計 `ukeireTotal`)・脅威すべてに対する安全度 `worstRisk` | `engine/advisor.dart` |
| 切る牌の代表 `Tile.representatives`(赤5と通常の5があれば通常) | `engine/tile.dart` |
| 副露の牌を集める `meldTilesOf` | `engine/meld.dart` |
| 端末内でエンジンが動くセッションの共通部分 `EngineSideSession`(ソロ・ホスト) | `session/game_session.dart` |
| 牌譜を記録しながら対局を始める `runWithPaifu` | `paifu/my_paifu_store.dart` |
| 経路の開始と失敗理由 `startLink`・`linkUnsupported` | `net/transport.dart` |
| 部屋名 `roomNameOf` | `net/protocol.dart` |
| 中断した対局のカード `SuspendedGameCard`(ホストの帯 `ResumeBanner` と参加者の復帰カードで共用。帯は保存の読み込み・破棄・読み直しも持つ) | `ui/widgets/resume_banner.dart` |
| BLE の広告の中身 `bleAdvertisementFor`・部屋の照合 `BleRoom.isRoom` | `net/ble_transport.dart` |
| テストの補助(牌の表記 `tiles`・待ち合わせ `waitUntil`・記録用のエージェント) | `test/helpers.dart` |
| 牌譜DB表記・鳴きブロック規約(鳴いた牌の位置 `calledTilePosition`、卓の副露表示も使う・暗槓で表向きに見せる2枚 `ankanFaceUp`・副露の並び `meldFaceTiles`=暗槓は両端伏せで赤は内側)・和了 description(`agariDescription`/`limitLabelFromDescription`) | `engine/paifu_record.dart` |
| 表示文言(局「東1局/南3局1本場」`kyokuLabel`・風「東家」`seatWindName`・符号付き点差 `formatSignedPoints`・ポイント「+50.3/▲12.0」`formatPt`・「第2試合」`gameNumberLabel`・翻符 `hanFuLabel`・和了要約 `winSummary`・流局要約 `tenpaiSummary`・CPU名 `cpuPlayerNames`) | `engine/display_text.dart` |
| 試合ラベル(「第1試合(A卓)」`matchLabelOf`・卓名 `tableLetterOf`)・複数卓判定(`PaifuDb.hasMultipleTables`/`multiTableDates`) | `paifu/paifu_db.dart`(データ型・純粋関数)/ `paifu/paifu_db_native.dart`(`PaifuDb` の sqlite 実装。Web は `paifu_db_stub.dart`) |
| 局の一覧の見出し(日付・試合・局)`KyokuInMatch.matchKyokuLabel` | `paifu/paifu_db.dart` |
| 牌譜の再生を始めてビューアを開く `openReplay`・`openDbReplay` | `ui/replay_launcher.dart` |
| 牌の表示名(「赤5萬」「東」`Tile.displayName`)・ドラ種集合 `Tile.doraKinds`・ドラと表示牌の変換 `Tile.doraFromIndicator`/`indicatorFromDora`・5→赤5 `Tile.redOf`・手牌から1枚抜く(実物優先、無ければ同種)`Tile.takeFrom`・理牌の比較 `Tile.compare` | `engine/tile.dart` |
| 局の進行(連荘 `dealerContinuesAfter`・次局と積み場 `nextKyokuOf`・最終局 `isFinalKyoku`)・牌譜DBの局の表記「2z3」の書き読み `roundNotation`/`parseRound` | `engine/kyoku_progress.dart` |
| 自風(席と親から `seatWindOf`)・相対席(下家=1 対面=2 上家=3 `relativeSeatOf`) | `engine/models.dart` |
| 河の表示規則(鳴かれた牌非表示・宣言牌横向きの移送 `riverDisplayPlan`) | `ui/widgets/table_widgets.dart` |
| 卓の寸法(縦横の構成 `tableLayoutOf`: 縦横比(半開きなら折り目の向き)で横長/縦長を決め、河・手牌・中央パネルの大きさと卓の領域を返す。手牌の下限 `minHandTileWidth`)・縦長かの判定 `isPortraitSize`・折り目の向き `isVerticalFold` | `ui/widgets/table_layout.dart` |
| 半開きの折り目の取り出し(`halfOpenFoldOf`・領域の座標に直す `localFoldOf`。平らなら null)・片側に収める余白 `foldSideInsets` | `ui/widgets/fold.dart` |
| 折り目を避ける画面の型(題名と操作 `FoldMenu`・2 列 `TwoPanes`・一覧 `FoldListView`・片側 `FoldSide`)。新しい画面はこのどれかに載せる | `ui/widgets/fold_layout.dart` |
| 卓の席の配置(上家・下家・中央の列。対局と読みクイズで共用)`TableSeats`・その中央の列 `CenterStack` | `ui/widgets/table_widgets.dart` |
| リーチ棒 `RiichiStick`・牌の列を折り目の左右に分ける `FoldSplit` | `ui/widgets/table_widgets.dart` |
| 近距離(nearby)の参加・切断の判定 `NearbyPeerGate`・受信の振り分け `SenderDemux` | `net/nearby_transport.dart` |
| 全面表示のときに安全領域の外も暗くする `ShadeInsets` | `ui/widgets/result_overlay.dart` |
| 牌の色付け(ツモ切り=muted・ドラ強調(`doraKindsFrom` は `Tile.doraKinds` の呼び出しのみ)・グロー優先順位) | `ui/widgets/tile_widget.dart` |
| 自分牌譜の日時・日付の書式 `ownPaifuStamp`/`ownPaifuDate`(`own_paifu_format.dart`)・一覧と読み込み `listOwnPaifu`/`loadOwnPaifu`・削除 `deleteOwnPaifu` | `paifu/own_paifu_files.dart` |
| 局のお気に入りキー `FavoriteStore.keyOf` | `paifu/favorite_store.dart` |
| 和了点の表示(本場を含み供託を除く。対局・再生・DB の一覧で共通)。DB は `DbSchema.agariDeclared` | `engine/payout.dart` の `declared` |
| 手動記録で同じ牌の枚数の上限(4枚・赤5は1枚・通常の5は3枚)を超えるか `RecordEngine.tileLimitProblem` | `record/record_engine.dart` |
| 手牌の枚数が合わない局(少牌・多牌)の判定 `hasTileCountFoul` | `paifu/kyoku_state.dart` |
| 読みクイズの区分名(テンパイ/イーシャンテン/それ以外 `YomiQuizProblem.categoryLabel`) | `paifu/yomi_quiz.dart` |

新しいルール計算・表示規則を書くときは、まず上の表のどこかに純粋関数として
置けないか検討する。エンジン内に直接書くのは、状態(進行)に不可分な部分だけ。
**共通化のタイミング**: 初めて作る処理を最初から共通化する必要はない。ただし
UIの言葉になっている概念(役・点数・牌・河・ドラ・順位・待ち など)を計算または
表示する処理を書くときは、「既にありそうか」を感じるかどうかに関係なく、
**書く前に必ずその概念名で grep する**(感覚は当てにならない。2026-09-16 に
同一セッション内で見ていた結果画面の役表示を見落として二重実装した)。
grep は概念名に加えて、**これから付けようとしている関数名とその語幹**
(`〜Label` `〜LabelOf` `format〜` `〜Text` `〜Name` `order〜` など)でも行う。
AIの命名は同じ概念なら似た名前に収束するので、候補名で引くと既存の同類が見つかりやすい。
見つかればその場で共通の純粋関数に一本化してから使う(2つ目が出た瞬間に統合する)。
表示規則(役の並び・ドラ表記・牌表記など)も対象。
**式・リテラルでも grep する**(2026-11-09 の監査で、名前では見つからないファイル内私的関数の
重複が 11 件溜まっていた): `(1 << (2 + han))` のような式、`['東', '南', '西', '北']` のような
リテラル表、`doraFromIndicator(` のような部品関数の呼び出しで引く。
重複しやすい式・リテラルは `test/duplicate_implementation_guard_test.dart` が
「決まったファイル以外に現れたら失敗」で見張っている。共有関数を新設したら、その本体にしか
現れない式を同テストに 1 行足す。

## 3. 開発の基本

- Flutterは常に `fvm flutter ...` を使う。
- 変更後は `fvm flutter analyze` と `fvm flutter test` を必ず通す。
  既存テストは挙動の仕様書なので、失敗したら「テストが正しいか」を先に疑う。
- 機能追加は実装前に事前検討(操作手順・画面構成・ルール整合)をユーザーと
  合意してから着手する。
- 開発の進め方の前提(完全バイブコーディング実験・テスト必須・
  リファクタリングはAI裁量)は docs/development-policy.md を参照。
- Mリーグ牌譜DB(konoui/m-league-game-db)はシーズン中でもスキーマが変わる。
  「TABLE.mdが変わった」「牌譜DBでエラー」「DBが更新されたか」は
  `check-paifu-db-schema` スキルで確認する(スナップショットは docs/paifu-db-schema.sql)。
  **DBの列の意味・値の集合・落とし穴は docs/paifu-db-notes.md** に集約し、新しい列を使う前に
  そこを読む/確かめた意味を書き足す(```check ブロックでスキルが再検証する)。
  改名され得る識別子は lib/paifu/db_schema.dart の `DbSchema` だけに書く。
- GitHub へ push する直前(初回・その後の不定期push)は `pre-publish-review` スキルで
  秘密情報・個人/端末固有情報・第三者テキスト・ライセンス表示・生成物混入を棚卸しする。
  GitHub 側の機能(Actions等)は使わない前提。
- **二重実装の監査(pre-publish-review スキル §3.5)は push 前だけでなく、機械的な条件で定期実施する**
  (2026-11-09 ユーザー決定。push が稀なので push 待ちでは 2 か月分溜まった)。
  条件: `fvm flutter test` の合計件数が **前回監査時から 50 件増えた**とき、または前回監査から
  **60 日**経ったとき(どちらか早い方)。件数は毎回のテスト実行で目に入るので、超えたら
  その作業の区切りで監査を走らせ、結果を docs/audit-log.md に 1 行追記する
  (日付・モデル名・全文で読んだか grep だけか・テスト件数・見つかった数)。
  grep だけで済ませず、変わったファイルと未読のファイルは全文で読み、重複は両方に同じ入力を与えて結果を比べる。
  見つかった重複は §2 の置き場所へ一本化し、式があれば guard テストに足す。

## 3.5 ripai-scope/(別プロジェクト・非公開)

- `ripai-scope/` は牌姿読み取りアプリ ripai-scope の別プロジェクト。Claude の作業ディレクトリと
  記憶を共有するためにここに置いているだけで、`.gitignore` で丸ごと非追跡、analyzer からも除外。
  **本リポジトリを GitHub に上げても一緒に上げない。** 規約の問題が確実にクリアできると
  判断できるまで public にしない(ユーザー決定 2026-09-27)。
- 特定リーグに依存しない汎用のアプリなので、§1(Mリーグルール絶対)は適用しない。
  流用するのはルールに依らない純粋関数(シャンテン・待ち・牌表記)のみ。
- `fvm flutter analyze` / `test` は親と別に `ripai-scope/` 内で実行する。
- 経緯・規約確認・設計上の前提は `ripai-scope/README.md` と `ripai-scope/docs/terms-review.md`。

## 4. DONOTCOPY/ の扱い(参照禁止・転記絶対禁止)

- `DONOTCOPY/` 配下のファイルは、**ユーザーの明示的な許可がない限り、一覧・読み取り・
  grep・検索結果への取り込みを含めて一切参照しない**。許可は依頼ごとに得る
  (一度の許可は次の作業には及ばない)。
- 許可を得て参照した場合でも、**その内容(文章・数値・データ・構造の写し)を
  コード・テスト・アセット・docs・スキル・記憶・コメントのどこにも埋め込まない**。
  要約・言い換え・一部抜粋も同じ。参照して得た知識は、その場の回答にだけ使う。
- うっかり読まないための機械的な習慣: grep/find は `lib/ test/ docs/` などディレクトリを
  指定して走らせ、リポジトリ全体を対象にするときは必ず `--exclude-dir=DONOTCOPY`
  (find なら `-path ./DONOTCOPY -prune`)を付ける。サブエージェントに探索させるときも
  同じ除外を指示に含める。
- `.gitignore` で非追跡だが、非追跡は理由ではない。公開の有無に関係なく上の2点を守る。
- pre-publish-review スキルの走査対象からも外れているので、混入の検査は機械に頼れない。
  「DONOTCOPY 由来のものを書いていないか」は作業のたびに自分で確認する。
