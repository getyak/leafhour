[English](README.md) | [简体中文](README.zh-CN.md) | [繁體中文](README.zh-Hant.md) | **日本語**

<h1>
  <a href="https://leafhour.com/ja">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="docs/readme-media/leafhour-dark.webp">
      <img src="docs/readme-media/leafhour-light.webp" width="100%" alt="Leafhour — Stay with a book.">
    </picture>
  </a>
</h1>

**Leafhour は私が作ったオープンソースの読書エージェントです。** 気になる一文についてその場で質問し、回答の根拠を原文で確かめて、続きに戻れます。手持ちの本でも、収録の名作でも使えます。

[**試し読み**](https://leafhour.com/read?book=gutenberg-alice&passage=01b38ea4c710a84b-p00008&layer=original&ui=ja) · [デモ](https://leafhour.com/#film) · [起動](#ローカルで動かす) · [セルフホスト](infra/linux/README.md)

## 『アリス』で質問する

試し読みにログインは不要です。質問したり読書位置を保存したりするには、leafhour.com にログインします。

> なぜアリスは、絵や会話のある本がいいと思ったのでしょう？

『不思議の国のアリス』の冒頭で “without pictures or conversations?” で終わる一文を選び、質問と一緒に送ります。回答の下の「参照記録と出典」を開き、引用をたどって原文を確かめます。同じ回答に戻ることも、そのページから読み続けることもできます。

![Leafhour のブラウザ版。左にアリスの原文、右にエージェントの回答と出典](docs/readme-media/reading-agent.webp)

デモの回答は事前に用意したものです。原文の選択、検索、引用元への移動は Leafhour の実際の操作です。<br>
[画面録画をダウンロード](docs/readme-media/reading-agent.mp4?raw=true)

<details>
<summary>元の画面録画をここで見る</summary>

![原文を選んで質問し、引用元を確かめて同じ回答に戻る画面録画](docs/readme-media/reading-agent-demo.webp)

</details>

<details>
<summary>参照範囲と音声での質問</summary>

章をまたいで読み比べたいときは、本のチャットで質問できます。エージェントは必要な箇所を調べます。初期設定で参照するのは開いている本です。[チャットの参照範囲と出典](docs/reading-chat-scope.md)

iPhone では声でも質問できます。文字起こしを有効にすると、送信した音声と文字起こしがチャットに残ります。 [iPhone の読書機能](docs/ios-reading-experience.md)

</details>

## ローカルで動かす

Node.js 22（22.13 以降）を使います。読書や本の取り込みに AI のキーは不要です。

```sh
git clone https://github.com/getyak/leafhour.git
cd leafhour
npm ci
npm start
```

[ローカルの書斎](http://127.0.0.1:8330/library)で収録の名作を読んだり、PDF、EPUB、TXT、Markdown を取り込んだりできます。スキャンした PDF には、許可した場合に設定済みの OCR を使えます。EPUB は書籍に指定された順序で取り込みます。[ファイルの上限と原本の保存方法](docs/book-upload-reading.md)

読書エージェントや AI 翻訳を使うには、[`.env.example`](.env.example) から `.env` を作り、`DEEPSEEK_API_KEY` を設定します。[設定](docs/configuration.md) · [ローカルデータとバックアップ](docs/local-instance.md) · [セルフホスト](infra/linux/README.md)。テストは `npm test` で実行します。

## 本と、自分の言葉を手元に

- **原文と訳文を読み比べる。** 別々に表示したり、並べて読んだりできます。直訳と意訳は個別に保存されます。 [読書言語と表示設定](docs/reading-preferences.md)
- **手持ちの本を取り込んで、続きから読む。** 読書位置を保存し、ダウンロード済みの章はオフラインで開けます。 [本の取り込み](docs/book-upload-reading.md) · [オフライン読書](docs/verification/2026-10-29-offline-reading-cache.md)
- **読んだこと、書いたことを振り返る。** ハイライトやメモ、質問から原文に戻れます。本をまたいでメモを検索し、Markdown で書き出せます。読書カレンダーでは、その日に読んだ本と読書時間を振り返れます。 [読書カレンダーとメモ](docs/reading-journal.md) · [書き出しと復元](docs/library-portability.md)

## 一文を残し、あとで考え直す

Web、iOS、macOS では、読み込んだ本が並ぶ「自分の本棚」が最初に開きます。「コミュニティのおすすめ」でパブリックドメインの本を試し読みして、気に入った本を本棚に追加できます。版や段落の ID は変わりません。ハイライトやコメント、考えは自分のアカウントに保存されます。

気になる一文に「読み返したい」と印を付けたら、入力欄を閉じてすぐに読書に戻れます。ハイライト、コメント、AI の回答の一部も残せます。「自分の考え」を開いたら、前の回答を表示する前に、今の考えを自分の言葉で書いてみてください。追記には日付が付きます。印を外したり元の解説の保存を取り消したりしても、書いた内容は残ります。

どの端末でも検索、振り返り、書き出しができます。同期済みの考えや以前のノートへの追記は書庫のバックアップから復元できます。端末内だけの本や未送信の下書きはその端末に残ります。版と段落を確認できれば原文に戻れます。出典が見つからなくても保存した抜粋は読めます。

プライバシー設定で AI に読書記録の閲覧を許可し、書庫のチャットで `/recall 自由について以前どう書いた？` と聞いてみてください。書名を忘れても本棚全体を検索できます。`/remember 今の反例を『森の生活』の自由についてのメモに追記して` と頼むと、エージェントの名前で追記され、自分の言葉は残ります。

外部の MCP アプリは一度に 1 冊に接続します。本棚への追加でアクセス権は付与されません。アプリの申請を承認すると、`reflection:read` で `reader_recall_reflections` がその本の考えや抜粋、追記を検索できます。`origin=user` なら自分が書いた内容だけを読みます。`reflection:write` で `reader_save_reflection` と `reader_append_reflection` がエージェント名義で新規作成や追記を行います。書き込み専用の場合は保存結果だけが返ります。A2A は許可した複数の本を振り返り、自分の本棚の結果を先に表示します。

## 読みかけの段落から聴く

Mac では読みかけの段落から再生すると、朗読に合わせて本文がスクロールします。別の箇所を読んでも再生位置に戻れます。声を切り替えても続きを聴けます。

![『不思議の国のアリス』の同じ章を開いた Mac の読書画面と iPhone の朗読画面](docs/readme-media/reading-on-mac-and-iphone.webp)

[iPhone・iPad](https://apps.apple.com/app/leafhour/id6828101923) · [macOS](https://leafhour.com/ja/beta#macos)

[**Mac の読書画面**](app/brand-assets/product/reading-room-900.webp) · [**iPhone の朗読画面**](app/brand-assets/product/ios-listening.webp) · [**ブラウザの対訳表示**](app/brand-assets/product/web-translation.webp)

<details>
<summary>音声の種類、試聴の感想と料金</summary>

朗読は、Leafhour で私が特に気に入っている機能です。ByteDance の Seed チームに感謝しています。Seed TTS 3.0 で中国語と英語の短い文章を聴いて、間の取り方や語り口に驚きました。私が ElevenLabs で気に入っている自然さに近いと感じます。

試したとき、Volcengine の中国本土向けコンソールには Seed TTS 3.0 が **課金対象 1 万文字あたり 1.50 人民元**と表示されていました。Eleven v4 Turbo の API 公開価格は **1 万文字あたり 0.40 米ドル**です。文字数の数え方は各社で異なり、実際の費用は文章やモデル、契約プランによって変わります。 [Seed 試用記録](docs/verification/2026-12-03-seed-online-listening.md) · [ElevenLabs API 料金](https://elevenlabs.io/pricing/api)

- **オンライン朗読。** Seed TTS 3.0 を設定した環境では、対応する本で使えます。Qwen、MiniMax、ElevenLabs のオンライン音声にも対応し、選べる音声はプラットフォームとサーバー設定によって変わります。 [オンライン朗読](docs/natural-narration.md)
- **Mac 本体での朗読。** Apple シリコン搭載の Mac で macOS 15 以降なら、**Qwen3-TTS 0.6B** または **1.7B** をダウンロードして、オフラインで音声を生成できます。どちらも私には聴きやすい音でした。システム音声や、同じ Mac で動かす音声サーバーも使えます。 [Mac の朗読設定](apps/macos/README.md#listening-voices)

</details>

## Mac でエージェントを切り替える

Leafhour 内蔵の読書エージェントは公式の **DeepSeek Harness（DSH）** で動きます。Mac 版の読書チャットでは、本体にインストール済みの **Codex CLI、Claude Code、Pi、OpenCode** も選べます。設定の **AI Engines** で実行ファイルを選び、**Test and Connect** の確認が済むと、読書チャットから切り替えられます。

Leafhour は現在の段落、質問、そのエンジンでの関連するやり取りを CLI に渡します。モデルや利用量は、各 CLI で設定したサービスに従います。 [Mac の AI エンジン設定](apps/macos/README.md#ai-engines) · [内蔵エージェントの参照範囲](docs/reading-chat-scope.md)

## 自分のエージェントをつなぐ

私は **Pile In** から自分の Leafhour につなぎ、本について話すこともよくあります。自分のエージェントをつなぐ方法は二つあります。

- **MCP で本を参照するツールを渡す。** 目次や章を読み、原文を検索して、本文に戻れる引用を取得できます。OAuth で `https://leafhour.com/api/mcp` につなぐ方法と、ローカルの stdio アダプターを使う方法があります。リモート接続は本ごとに許可し、初期設定は読み取り専用です。アクセスはいつでも取り消せます。 [OAuth 接続](docs/mcp-oauth.md) · [ローカルの stdio](docs/mcp-reading.md) · [Leafhour 読書スキル](skills/leafhour-reading/SKILL.md)
- **A2A（Agent-to-Agent）で読書の作業を依頼する。** ローカルゲートウェイでは、許可された章を調べ、メモを振り返り、複数の章から原文を集められます。結果には本文へのリンクが付きます。アカウントの許可を別途設定すれば、質問と原文を読み返しリストにまとめ、書斎に保存することもできます。 [A2A 接続](docs/reading-a2a.md) · [読み返しリストの検証](docs/verification/2026-12-04-reading-plan-eval.md)

たとえば、こんな依頼ができます。

> この 1 か月に読んだ本を 2 冊選び、ルールが選択にどう影響するかについて私が残した質問を探して。両方の原文を読み比べて、週末に 30 分で読み返すリストを作り、Leafhour に保存して。

<details>
<summary>MCP ツール一覧</summary>

接続と読み取りには `reader_get_connection`、`reader_get_manifest`、`reader_get_context`、`reader_get_chapter`、`reader_search` などを使います。

利用できるツールは接続方式と許可された権限で変わります。`reader_get_notes`、`reader_get_reading_activity`、`reader_get_annotations`、`reader_add_highlight`、`reader_add_annotation`、`reader_add_comment` の説明は [stdio](docs/mcp-reading.md) と [OAuth](docs/mcp-oauth.md) のガイドにあります。章をまたいだ原文の参照とローカル A2A は[連携ガイド](docs/reading-agent-interop.md)を参照してください。

</details>

## プロジェクトとライセンス

[スクリーンショットと広報素材](docs/design/leafhour-promotion/README.md) · [カタログと底本](docs/world-catalog.md) · [iPhone・iPad 版のソース](apps/ios/README.md) · [macOS 版のソース](apps/macos/README.md) · [セキュリティ](SECURITY.ja.md)

Leafhour のコードは [AGPL-3.0](LICENSE) で公開されています。底本と権利情報はカタログの各作品に記載しています。個人の書籍と読書記録はソースコードのリポジトリとは別に保存されます。
