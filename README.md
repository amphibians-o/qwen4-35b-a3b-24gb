# Qwen4-35B-A3B at 109 tok/s on a single 24 GB GPU

36 GB of weights, one 24 GB card, 262,144-token context. This repo is the exact serving configuration, the benchmark that produced the numbers, and the raw results.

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
$env:OPENAI_API_KEY = '...'
./bench/bench-openai-tps.ps1 -BaseUrl http://127.0.0.1:8080/v1/chat/completions -Model qwen4-35b-a3b
```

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

## 同じ機材での前のモデル

| model | engine | decode |
| --- | --- | ---: |
| GLM-5.3-Flash 2.05bpw @ 262,144 | Maya v1.1.82 | 11.4 tok/s |
| Qwen4-35B-A3B UD-Q4_K_M @ 262,144 | Strata 0.2.27 `--spec 2` | 109.3 tok/s |

モデルも量子化もエンジンも違うので、これは性能順位ではなく「同じ 24 GB の箱が何を出せるようになったか」の記録。GLM の値は 2026-11-27 の受け入れ試験（生成 4 本の平均）。

## 再現について

- エンジン: Strata 0.2.27（`build-ws-sm75`、CUDA 13.3 でビルド）
- モデル: `unsloth/Qwen4-35B-A3B-GGUF` の `UD-Q4_K_M`（2 シャード + MTP ドラフタ）
- `trunk.gguf` / `strata-pack` / `expert-profile.bin` はこの機材向けにローカルで生成した派生物で、ライセンスの都合で同梱していない。同じモデルとエンジンがあれば同じ手順で作り直せる。

## 注意

- 数値は 1 台・9 本の実測で、1 本ごとのばらつきは 92.7〜145.4 tok/s。保証値ではない。
- VRAM 24 GB を前提にした設定。GPU が変われば `--vram-reserve-mib` と `--kv-resident` は調整が要る。
