# Matrix を使う構想(妄想段階・着手予定なし)

2026-12-03 時点の検討メモ。**取り組む予定は今のところ無い**(ユーザー判断)。
Matrix(https://matrix.org/)という材料を使うネタとして面白そうなので、調べた事実と
検討の筋道を残しておく。着手するときは、下の「調べた事実」の版と日付が古くなっていないかを先に確かめる。

## 0. きっかけ

ユーザーの構想: **大会を開いて全国で対戦し、それを覗き見る人たちが閲覧アプリまで自作できる**。
この構想に至るまでに、Matrix を「通信経路」として見た評価を 2 段階経ている(§1・§2)。
結論が変わったのは §3 で、用途を「自分たちが遊ぶ」から「公開の対局を流す」に変えたとき。

## 1. 通信経路としての評価: 遠隔対局の中継にしかならない

現在の対戦通信(transport-design.md)は、ホスト端末が状態を持ち、席ごとに別の GameView を送る構成。
経路は WebSocket(LAN・テザリング)/ 近距離 P2P / BLE で、いずれも**室内・近接専用**。

Matrix を 4 つ目の経路として載せる場合の対応:

- 卓 = ルーム 1 つ。発見・入室は mDNS / BLE 広告の代わりに招待 or ルームエイリアス
- 席ごとの非公開情報(手牌)は **send-to-device** で端末宛てに送る。
  ルームイベントはルームの参加者全員に届くので手牌は載せられない
- send-to-device はオフライン端末宛てを保持し、各端末に 1 回だけ届ける(仕様)。
  同名で席に復帰する既存の再接続と相性がよい
- 既存の整形層の下に「ホスト⇔参加者 1 組 = send-to-device を包んだ 1 本のバイトリンク」として載る。
  JSON 内で運ぶのでバイナリ不可(base64)と宣言。経路分岐を整形層に持ち込まない方針(2026-09-12)と矛盾しない
- HTTP だけで通るので、Web 版で切った通信対局を戻せる候補になる(未確認)

ただし**用途が遠隔対局の中継だけなら、独自の中継サーバの方が簡単**。部屋コードでホストと参加者を
つないでバイト列を流すだけの中継なら、ホスト権威の構成・整形層・プロトコルはそのまま使え、
アプリ側の変更は WebSocket の接続先程度で済む。Matrix 側には send-to-device への包み直し・
/sync のロングポーリング・アカウント登録の流れが新たに要る。

Matrix に残る差は**サーバを自分で運用しなくて済む**ことだけで、それも次の理由で確かではない:

- matrix.org の規約はゲームの通信の可否を書いていない(§4)
- 4 人全員に 18 歳以上・メール確認済みのアカウントが要る(matrix.org の場合)
- レート制限はサーバ次第で、打牌の頻度に耐えるか未測定

## 2. アプリ自身をホームサーバにする案: 可能だが利点が消える

- ホームサーバは HTTP サーバにすぎず、技術的には埋め込める。2020 年の P2P Matrix は Dendrite(Go)を
  クライアントに埋め込んでいた(記事の存在はブログ一覧で確認、仕組みの詳細は記憶による・未再読)
- しかし**外からホスト端末に届かない問題は今と同じ**(モバイル回線のキャリアグレード NAT、
  iOS のバックグラウンド停止)。Matrix の価値だった「常時つながる他人の中継」が無くなる
- 連合にはサーバ名の解決・有効な TLS 証明書・外から届くポートが要り、スマホには難しい
  (サーバ間 API の記憶による・今回未再読)。連合しないなら、今の WebSocket ホストを
  Matrix 形のエンドポイントで作り直すだけになる
- Dart 製ホームサーバは見当たらない。Dendrite の組み込みは AGPL / Element 商用ライセンスで、ベータのまま
- P2P Matrix は Pinecone(BLE・LAN・インターネット中継を束ねるオーバーレイ網)で到達性を解こうとしていた。
  「経路を増やす」実験と発想は近いが、関連記事は 2021 年が最後

## 3. 本命: 大会・観戦のための公開プロトコルとして

「閲覧アプリを誰でも作れる」「複数の主催者がいても同じ閲覧アプリが使える」が要件になると、
独自サーバ + 公開 API では得にくい性質が効いてくる。

### Matrix が効く点

- 卓のルームのタイムラインがそのまま対局の記録になり、観戦者はクライアント・サーバ API を叩くだけで読める
- イベント型を定めて公開すれば、別団体が別サーバで開いた大会も同じ閲覧アプリで見られる(連合の本来の使いどころ)
- 選手・観戦者はどのサーバのアカウントでも参加できる(主催者のサービスへの登録を強制しない)
- 公開範囲(history_visibility = world_readable)、権限レベルによる書き込み制限、観戦チャット用の別ルームが既存の部品で作れる

### 構成の要点

- **進行役を選手の端末から外す。** 今はホスト役の選手端末が山を持つので、大会では山を覗ける。
  主催者が動かす進行役ボットに GameEngine を載せ、選手 4 人は全員参加者にする。
  エンジンは純粋な Dart なので、画面なしのボットとして動かせる見込み(未確認)
- **非公開と公開を分ける。** 手牌は進行役ボットから send-to-device で本人だけに。
  打牌・鳴き・和了は卓のルームに公開イベントとして流す
- **観戦者に手牌を見せるなら遅延を入れる。** 選手が観戦画面を覗く「ゴースト」対策として、
  手牌は局終了後に公開する / 全情報を数分遅らせた別ルームに流す、のどちらか。大会ルールとして決める
- **イベント型を牌譜 DB と揃える。** 自分牌譜 JSON は本家牌譜 DB と互換にする方針があるので、
  公開イベントをその形にすればタイムラインがそのまま牌譜になり、既存の牌譜ビューアや第三者の閲覧アプリの土台になる。
  型名は仕様に従い Java パッケージ名の規約で名前空間を切る(m. は予約)

### 難しい点

- **信頼の基点は主催者のサーバ。** Matrix のイベントはユーザーではなくサーバが署名する。
  記録の正しさは進行役ボットとそのホームサーバを信じるかどうかに尽きる(改ざん不能な記録にはならない)
- **連合をまたぐ遅延が未知。** 選手が別サーバだと打牌ごとにサーバ間を往復する。
  決勝などは主催者サーバに選手アカウントを揃える運用もあり得る
- **選手用アプリには §4 の制約が残る**(SDK の AGPL、E2EE、matrix.org の規約)。
  進行役ボットは主催者サーバに載るのでレート制限は主催者が決められる

位置づけ: これは「アプリに通信経路を足す」話ではなく「麻雀の対局を流す公開プロトコルを設計する」話。
成果物の中心はイベント型の公開仕様と進行役ボットで、このアプリはその上のクライアントの 1 つになる。

## 4. 調べた事実(2026-12-03 取得)

| 項目 | 内容 | 確度・出典 |
|---|---|---|
| 仕様の版 | Matrix Specification v1.19 | spec.matrix.org/latest で確認 |
| 受信方式 | クライアント・サーバ API の受信は /sync のロングポーリング(timeout 既定 0ms)。WebSocket は見当たらない。遅延の数値規定なし | 仕様 Client-Server API「Syncing」で確認 |
| カスタムイベント型 | 任意に作れる。Java パッケージ名規約、仕様の例は com.example.game.score | 仕様 Architecture「Events」で確認 |
| イベントサイズ | 署名込みの完全なイベントで 65536 バイト以下 | 仕様「Size limits」で確認 |
| ルームイベントの到達範囲 | 十分な権限を持つ参加者全員。特定メンバーだけに送る手段はない | 仕様 Architecture「Room structure」で確認 |
| send-to-device | ルームの履歴に残さないデータ用。オフライン端末宛ては配送まで保持、到着順に列挙、各端末に 1 回だけ配送。1 回の /sync で 100 件が推奨上限。バイト上限の記載なし。連合越しに転送される | 仕様ソース send_to_device.md で確認。宛先指定の body 構造は原文未読 |
| ephemeral イベント | 仕様が定めるのは typing と receipt のみ。カスタムの ephemeral 型は見当たらない | 仕様ソース typing_notifications.md で確認 |
| history_visibility | world_readable / shared(既定)/ invited / joined | 仕様ソース history_visibility.md で確認 |
| レート制限 | サーバは制限すべき(M_LIMIT_EXCEEDED、Retry-After)。数値はサーバ任せ | 仕様で確認。Synapse の既定値は未確認 |
| ゲスト登録 | kind=guest はあるが、全サーバが対応するとは限らない | 仕様 POST /register で確認 |
| Dart SDK | Matrix 公式の SDK 一覧で Dart は famedly の matrix のみ。18.0.1(2026-12-01)、AGPL-3.0、Android/iOS/macOS/Linux/Windows/web。E2EE には vodozemac が要り、Web では wasm 化が要る | matrix.org/ecosystem/sdks、pub.dev、GitHub の LICENSE で確認。-only か -or-later かは資料間で不一致 |
| MatrixRTC | MSC4143 は 2026-10-21 マージ。トランスポートはメディア用(LiveKit SFU、MSC4195)。提案文は用途にゲームを挙げるが、任意データのチャネルは定義していない | GitHub の PR と提案文(ブランチ版)で確認 |
| Third Room | Matrix で交渉した WebRTC データチャネルのフルメッシュ。ブログの最終記事は 2023-06 | matrix.org ブログで確認。終了宣言は未確認 |
| P2P Matrix / Pinecone | ブログ記事は 2020-06・2021-05 が最後。正式な状態は不明 | ブログ一覧で確認 |
| Dendrite | ベータ。Matrix 財団は 2023-11 に Synapse/Dendrite の開発へ資金を出さないと表明(Element がフォーク) | matrix.org の server 一覧・ブログで確認 |
| matrix.org の規約 | 規約 3.1.0(2025-07)。18 歳以上、確認済みメールアドレス必須。過負荷を与える利用の禁止、SLA なし。ゲーム利用の明記なし。AUP ページは 404 | matrix.org/legal/terms-and-conditions で確認 |
| matrix.org の容量制限 | 無料プランは添付 10MB/件、100MB/24h 等。メッセージ・イベントの内容は数えない | matrix.org/homeserver/pricing で確認 |

ライセンスの注意: このリポジトリのコードは MIT License。MIT のコードは AGPL の作品に組み込めるので
SDK を使うこと自体は妨げられないが、AGPL の SDK をリンクしたアプリを配布するなら、そのアプリ全体を
AGPL の条件(ソースの提供など)で配布することになる。回避策は E2EE を諦め、/sync・ルーム操作・
sendToDevice の 3 系統だけを HTTP で自前実装すること。第三者が作る閲覧アプリは各自の自由。

## 5. 未確認のまま残したこと

- send-to-device の宛先指定(user_id × device_id)の body 構造を仕様原文で
- Megolm の鍵を誰に配るか(全参加者の端末か)を仕様原文で
- Synapse の既定レート制限と、send-to-device がその対象か
- 実サーバでの /sync 往復遅延(同一サーバ内・連合越し)
- flutter_vodozemac の対応プラットフォームと、Web での E2EE の実動
- matrix.org でゲームの通信が許されるか(AUP が 404 のため未読)
- GameEngine をボット(画面なし Dart プロセス)として動かせるか

## 6. 小さく試すなら(未着手)

自前の Synapse に進行役ボットと CPU 4 人を置き、閲覧アプリの代わりに Element で卓のルームの
タイムラインが読めるところまで。ここで連合なしの /sync 往復遅延とレート制限も測れる。
遠隔対局だけが目的に戻った場合は、Matrix ではなく独自の中継サーバ(§1)を先に検討する。

## 出典

- Matrix Specification v1.19 https://spec.matrix.org/latest/ (Client-Server API、Olm & Megolm)
- 仕様ソース(matrix-org/matrix-spec、main)content/client-server-api/modules/ の
  send_to_device.md / history_visibility.md / typing_notifications.md / end_to_end_encryption.md
- SDK 一覧 https://matrix.org/ecosystem/sdks/ 、サーバ一覧 https://matrix.org/ecosystem/servers/
- famedly Matrix Dart SDK https://pub.dev/packages/matrix 、https://github.com/famedly/matrix-dart-sdk
- MSC4143 https://github.com/matrix-org/matrix-spec-proposals/pull/4143
- Third Room TP2(2023-06-07)https://matrix.org/blog/2023/06/07/introducing-third-room-tp-2-the-creator-update/
- Synapse/Dendrite の今後(2023-11-06)https://matrix.org/blog/2023/11/06/future-of-synapse-dendrite/
- matrix.org ホームサーバ規約 https://matrix.org/legal/terms-and-conditions/ 、料金 https://matrix.org/homeserver/pricing/
