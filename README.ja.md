<p align="center"><img src="app/brand-assets/leafhour-mark.svg" width="60" height="60" alt=""></p>

<h1 align="center">Leafhour</h1>

<p align="center"><strong>読みたい一冊を読み進める、オープンソースの読書エージェント。</strong></p>

[English](README.md) | [简体中文](README.zh-CN.md) | [繁體中文](README.zh-Hant.md) | **日本語**

手持ちの本を取り込むか、パブリックドメインの名作を選びます。気になった一文があれば、その場で質問。回答から引用元を開いて、本文の続きを読めます。心に残ったことは、自分の言葉で書き留めておけます。

[**ブラウザで『不思議の国のアリス』を読む**](https://leafhour.com/read?book=gutenberg-alice&passage=01b38ea4c710a84b-p00008&layer=original&ui=ja) · [iPhone・iPad](https://apps.apple.com/app/leafhour/id6828101923) · [macOS](https://leafhour.com/ja/beta#macos) · [ローカルで動かす](#ローカルで動かす) · [プロモーション素材とスクリーンショット](docs/design/leafhour-promotion/README.md)

![Leafhour のブラウザ版。左にアリスの原文、右にエージェントの回答と出典](docs/readme-media/reading-agent.webp)

[**画面録画をダウンロード**](docs/readme-media/reading-agent.mp4?raw=true) · 英語の画面を使用し、回答はデモ用に用意しました。原文の選択、ツールの実行、引用元への移動は実際のアプリで行っています。

<details>
<summary>デモをこのページで見る</summary>

![原文を選んで質問し、引用元を確かめて同じ回答に戻る画面録画](docs/readme-media/reading-agent-demo.webp)

</details>

## 質問から、もう一度本文へ

> なぜアリスは、絵や会話のある本がいいと思ったのでしょう？

『不思議の国のアリス』で一文を選択し、質問と一緒に送ります。回答の下で、エージェントが調べた内容を確認できます。「参照記録と出典」を開いて引用箇所へ移動したあとは、同じ回答に戻ることも、そのページから読み続けることもできます。

章をまたいで読み比べたいときは、本のチャットで質問できます。エージェントは必要な箇所を調べます。初期設定で参照するのは開いている本です。[チャットの参照範囲と出典](docs/reading-chat-scope.md)

パブリックドメインの本文はそのまま試し読みできます。質問したり読書記録を保存したりするには、leafhour.com にログインします。

## 自分の読み方で

- **原文と訳文を行き来する。** 別々に表示したり、並べて読んだりできます。直訳と意訳はそれぞれ下書きとして保存されます。[読書言語と表示設定](docs/reading-preferences.md)
- **読みかけの段落から聴く。** 朗読を聴きながら本文を追い、聴き終えたところから読書に戻れます。ダウンロードした章はオフラインで読めます。[オフライン読書](docs/verification/2026-10-29-offline-reading-cache.md) · [朗読](docs/natural-narration.md)
- **自分の言葉を残す。** ハイライトやメモから原文に戻れます。複数の本を横断してメモを探し、読書記録を書き出せます。[マイノート](docs/reading-journal.md) · [書き出しと復元](docs/library-portability.md)

![『不思議の国のアリス』の同じ章を開いた Mac の読書画面と iPhone の朗読画面](docs/readme-media/reading-on-mac-and-iphone.webp)

[**Mac の読書画面**](app/brand-assets/product/reading-room-900.webp) · [**iPhone の朗読画面**](app/brand-assets/product/ios-listening.webp) · [**ブラウザの対訳表示**](app/brand-assets/product/web-translation.webp)

## 自分のエージェントをつなぐ

[MCP の OAuth 接続](docs/mcp-oauth.md)で `https://leafhour.com/api/mcp` につなぐか、[ローカルの stdio アダプター](docs/mcp-reading.md)を使います。本と権限を選び、アクセスはいつでも取り消せます。リモート接続は初期設定で読み取り専用です。[Leafhour 読書スキル](skills/leafhour-reading/SKILL.md)には、原文を読んで出典を確かめる手順がまとまっています。

<details>
<summary>MCP ツール一覧</summary>

接続と読み取りには `reader_get_connection`、`reader_get_manifest`、`reader_get_context`、`reader_get_chapter`、`reader_search` などを使います。

利用できるツールは接続方式と許可された権限で変わります。`reader_get_notes`、`reader_get_reading_activity`、`reader_get_annotations`、`reader_add_highlight`、`reader_add_annotation`、`reader_add_comment` の説明は [stdio](docs/mcp-reading.md) と [OAuth](docs/mcp-oauth.md) のガイドにあります。章をまたいだ原文の参照とローカル A2A は[連携ガイド](docs/reading-agent-interop.md)を参照してください。

</details>

## ローカルで動かす

Node.js 22（22.13 以降）を使います。

```sh
git clone https://github.com/getyak/leafhour.git
cd leafhour
npm ci
npm start
```

[ローカルの書斎](http://127.0.0.1:8330/library)を開きます。収録の名作を読んだり、PDF、EPUB、TXT、Markdown を取り込んだりするのに AI のキーは不要です。スキャンした PDF には、許可した場合に設定済みの OCR を使えます。EPUB は書籍に指定された順序で取り込みます。[ファイルの上限と原本の保存方法](docs/book-upload-reading.md)

読書エージェントや AI 翻訳を使うには、[`.env.example`](.env.example) から `.env` を作り、`DEEPSEEK_API_KEY` を設定します。[設定](docs/configuration.md) · [ローカルデータとバックアップ](docs/local-instance.md) · [セルフホスト](infra/linux/README.md)。テストは `npm test` で実行します。

## プロジェクトとライセンス

[カタログと底本](docs/world-catalog.md) · [iPhone・iPad 版のソース](apps/ios/README.md) · [macOS 版のソース](apps/macos/README.md) · [セキュリティ](SECURITY.ja.md)

Leafhour のコードは [AGPL-3.0](LICENSE) で公開されています。底本と権利情報はカタログの各作品に記載しています。個人の書籍と読書記録はソースコードのリポジトリとは別に保存されます。
