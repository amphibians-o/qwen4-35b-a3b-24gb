# Qwen4-35B-A3B at 109 tok/s on a single 24 GB GPU

36 GB of weights, one 24 GB card, 262,144-token context. This repo is the exact serving configuration, the benchmark that produced the numbers, and the raw results.

![capability card](assets/card.png)

## 数字

| | |
| --- | --- |
| GPU | Quadro RTX 6000 24 GB ×1 |
| CPU | Xeon Gold 5222 (8 threads) |
| RAM | 127 GB |
| CUDA | 13.3 |
| Model | Qwen4-35B-A3B · UD-Q4_K_M (36 GB, unsloth) |
| Context | 262,144 tokens, KV cache in int8 (Q8_0) |
| Decode | **109.3 tok/s**（9本の中央値）· 範囲 92.7–145.4 |
| Sampling | temperature 0, top_p 1, seed 42, thinking off |

The model file is 12 GB larger than the card's VRAM, so the interesting part is not the GPU: it is which bytes stay resident and which are read on demand.

## 計測

`bench/bench-openai-tps.ps1` — one warmup of 64 tokens (excluded), then three 256-token generations from three unrelated Japanese prompts, through the OpenAI-compatible endpoint. Decode speed comes from the response's own `timings.predicted_n / timings.predicted_ms`, so it measures the generation window and not the wall clock.

```powershell
$env:OPENAI_API_KEY = '...'     # サーバーにキーが無ければ不要
$BASE_URL = '<自分のサーバーの base URL>'
./bench/bench-openai-tps.ps1 -BaseUrl "$BASE_URL/v1/chat/completions" -Model qwen4-35b-a3b
```

`-BaseUrl` は環境ごとに違うので外から渡す。手元のサーバーはループバックにだけ bind し、認証を足さない限り外に出さない前提で使う。

Three runs on the same day, same protocol (`results/2026-12-08-quadro-rtx-6000.json`):

| run | tok/s |
| --- | --- |
| 1 | 109.30 / 134.67 / 100.60 |
| 2 (after a service restart) | 109.11 / 127.15 / 92.65 |
| 3 (through this repo's script) | 145.40 / 121.13 / 93.65 |

9 本の中央値 109.3 tok/s、範囲 92.7–145.4。同じ条件でも 1 本ごとのばらつきはこのくらい出る。

## 設定

`config/serving.json` is the sanitized form of the running configuration (paths replaced by placeholders).

| flag | why it is there |
| --- | --- |
| `--native trunk.gguf` + `--native-dense-gguf` | dense 部分は GGUF のまま読む |
| `--ple-gguf <shard 2>` | per-layer embedding / engram table |
| `--expert-profile expert-profile.bin` | 学習済みのエキスパート配置（どの専門家を常駐させるか） |
| `--expert-cache auto` | 残りは必要になった時に読む |
| `--prefill 512` | prefill のバッチ |
| `--kv int8 --kv-resident 32768` | KV を int8 にし、32K 分だけ常駐 |
| `--vram-reserve-mib 1536` | デスクトップと他のプロセス用に残す |
| `--spec 2` | 投機デコード 2 | 
| `--mtp mtp-rt` | MTP ドラフタ |
| `--max-context 262144` | 262K のコンテキスト |

## Credits

この設定は一人で作ったものではない。下の積み木の上に、この機材向けの調整と計測だけを足している。

| 何を | 誰が |
| --- | --- |
| ベースモデル Qwen4-35B-A3B | Qwen team（Apache 2.0） |
| `UD-Q4_K_M` の GGUF（このリポジトリが読む実ファイル。sha256 一致を確認） | [unsloth](https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF) |
| Strata 本体とサービングのフラグ設計 | [Niko1221 and the Strata contributors](https://github.com/Niko1221/Strata)（MIT） |
| Maya（Qwen4 対応・MTP ドラフタ・engram テーブル・拒否方向ベクトル） | [mw00 / project-maya](https://github.com/mw00/project-maya)（MIT） |
| Maya 用の Qwen4 付属ファイル（MTP / engram / refusal-direction） | [peasantsmith](https://huggingface.co/peasantsmith/Qwen4-35B-A3B-Maya-GGUF) |
| GGUF 形式とカーネルの系譜 | [ggml-org / llama.cpp](https://github.com/ggml-org/llama.cpp) |

**無検閲化（refusal-direction）について**: Qwen4 の無検閲版の系譜は peasantsmith の Maya-GGUF リポジトリと Maya の ablation 実装によるもの。このリポジトリの設定には、そのベクトルを当てる指定を**入れていない**（`config/serving.json` に該当フラグなし）。使う場合は出所とライセンスを確認したうえで。

**このリポジトリ側でやったこと**: この 24 GB 機向けの `trunk.gguf` / `strata-pack` / `expert-profile.bin` の生成、`--kv-resident` と `--vram-reserve-mib` の詰め、計測プロトコル（warmup 除外・3×256・fixed sampling）、ベンチスクリプト、実測データ。

**計測とリポジトリ作成**: Hermes Agent 上の **DeepSeek-V4.1-Flash-1017** が、設定の切り分け・ベンチ実行・この README とデータの作成までを担当した。数字はこの 1 台の実測で、モデルやカードが変われば同じ値にはならない。

## 再現について

- エンジン: Strata 0.2.27（`build-ws-sm75`、CUDA 13.3 でビルド）
- モデル: `unsloth/Qwen4-35B-A3B-GGUF` の `UD-Q4_K_M`（2 シャード + MTP ドラフタ）
- `trunk.gguf` / `strata-pack` / `expert-profile.bin` はこの機材向けにローカルで生成した派生物で、ライセンスの都合で同梱していない。同じモデルとエンジンがあれば同じ手順で作り直せる。

## 注意

- 数値は 1 台・9 本の実測で、1 本ごとのばらつきは 92.7〜145.4 tok/s。保証値ではない。
- VRAM 24 GB を前提にした設定。GPU が変われば `--vram-reserve-mib` と `--kv-resident` は調整が要る。
