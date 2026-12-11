# GMornTestRunner

## 概要

Godotのテストを、正しい実行環境で回すシェル台本。

テストは2種類ある。取り違えると、音声の実再生や演出の途中状態を見るテストが常に落ちるか、検証されないまま通ったことになる。

| 種類 | 何を見るか |
| --- | --- |
| ヘッドレス | シーン生成、状態遷移、計算、保存変換、入力のルーティング |
| 通常描画 | `AudioStreamPlayer` の実再生、`Tween` の実時間演出、Shader、マウス挙動 |

Godotアドオンではないので `addons/` には置かない。`tools/gmorn_test_runner` あたりへ submodule として入れる。

## 動作環境

- bash 3.2 以上（macOSの既定でも動く）
- perl（macOS・多くのLinuxに元から入っている）
- Godot 4.x（4.7で確認）

`timeout` は使わない。macOSの既定には入っていないため、時間切れは perl で行う。

## 何ができるか

- **通ったように見えるものを落とす**。`SCRIPT ERROR` / `ERROR:` / `Failed to load` が出ていれば、成功の印が出ていても失敗として扱う。
- **Godotを残さない**。時間切れの子プロセスを `kill` まで行う。
- **こぼれだけをやり直す**。終了時に `N resources still in use at exit` だけが出たときに限り、一度やり直す。エンジン側の解放順で時々出るためで、他のエラーが混じっていればそのまま落とす。
- **窓を勝手に開かない**。既定はヘッドレスのみ。描画テストは頼まれたときだけ回し、窓は画面の外へ置く。
- **後始末を最後に置く**。保存を扱うテストが本物の置き場に残骸を作っていないかを見る枠を、必ず全テストの後に回す。

## 使い方

### 1. 取り込む

```
git submodule add https://github.com/TsukumiStudio/GMornTestRunner.git tools/gmorn_test_runner
```

台本は自分の居場所の2つ上をプロジェクトの根と見なす。別の場所へ置くときは `GMORN_TEST_PROJECT` を渡す。

### 2. 一覧の書き付けを作る

既定では `tests/tests.conf` を読む。

```
# 窓を開かずに回せるもの
[headless]
smoke
save_round_trip
button_inheritance

# 本物の窓と音が要るもの
[render]
audio_runtime
window_scaling

# 全テストの後に回すもの
[cleanup]
save_isolation
```

`#` から後ろと空行は読み飛ばす。名前は `tests/<名前>_test.gd` に対応する。書いた名前のファイルが無ければ落ちる。黙って読み飛ばすと、消したテストに気付けない。

### 3. テストを書く

`SceneTree` を継いで、最後に印を出す。

```gdscript
extends SceneTree

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	assert(1 + 1 == 2)
	print("MY TEST: PASS")
	quit(0)
```

印は既定で `TEST: PASS` を含むかどうかで見る。`_initialize()` で直に始めず `call_deferred` を挟むのは、木が動き出してからでないと自動読み込みを引けないためである。

### 4. 回す

```
tools/gmorn_test_runner/run_tests.sh            ヘッドレスのみ（既定）
tools/gmorn_test_runner/run_tests.sh headless   同上
tools/gmorn_test_runner/run_tests.sh render     通常描画のみ（窓が開く）
tools/gmorn_test_runner/run_tests.sh all        両方（窓が開く）
```

ヘッドレスは既定で4並列。`[render]` は `--jobs` にかかわらず1本ずつ実行する。並列安全性を確認した描画テストは `[render_parallel]` に置き、`GMORN_TEST_RENDER_JOBS` で同時実行数を指定する（既定1）。並列組の全件終了後に逐次組を開始する。どちらも `render` / `all` で実行し、保存先・ログはテスト単位で分離する。ヘッドレスの並列数は次のように指定できる。

```sh
tools/gmorn_test_runner/run_tests.sh --jobs 1 headless
GMORN_TEST_JOBS=8 tools/gmorn_test_runner/run_tests.sh headless
```

各テストは別Godotプロセスで実行し、`HOME` と `XDG_DATA_HOME` も分ける。
通常描画の前に `prepare_userdata.gd` をヘッドレスで実行して保存先を作る。Godot 4.7のレンダラーは初回の保存先を作らずにシェーダーキャッシュを開く。
スクリプトエラーはassert以外も検出し、タイムアウトを待たずに停止する。
失敗時は終了コード・所要時間とログの場所を表示し、調査用ログを残す。

既定で窓を開かないのは、描画テストの窓を画面の外へ置いてもOSが前面へ出し、焦点とマウスを奪うため。

包み台本を1つ置いておくと短く書ける。

```sh
#!/bin/sh
# tools/run_tests.sh
set -eu
cd "$(dirname "$0")/.."
GMORN_TEST_SILENT_ENV=MYGAME_SILENT exec tools/gmorn_test_runner/run_tests.sh "$@"
```

### 5. 動かし方を変える

| 環境変数 | 何を決めるか | 既定 |
| --- | --- | --- |
| `GODOT_BIN` | Godot実行ファイル | `godot` → `/Applications/Godot.app/...` |
| `GMORN_TEST_PROJECT` | プロジェクトの場所 | 台本の2つ上 |
| `GMORN_TEST_MANIFEST` | 一覧の書き付け | `<置き場>/tests.conf` |
| `GMORN_TEST_DIR` | テストの置き場 | `tests` |
| `GMORN_TEST_SUFFIX` | 名前の後ろ | `_test.gd` |
| `GMORN_TEST_TIMEOUT` | 1本あたりの制限秒 | `240` |
| `GMORN_TEST_MARKER` | 成功の印 | `TEST: PASS` |
| `GMORN_TEST_RENDER_JOBS` | `[render_parallel]` の同時実行数。正の整数 | `1` |
| `GMORN_TEST_JOBS` | 同時に走らせる本数（`--jobs`が優先） | `4` |
| `GMORN_TEST_LANGUAGE` | Godot へ渡す `--language`（起動確認・ヘッドレス・描画） | 端末の言語 |
| `GMORN_TEST_TIME_SCALE` | ヘッドレスでGodotへ渡す `--time-scale` | 指定なし |
| `GMORN_TEST_SILENT_ENV` | 回している間だけ `1` にする環境変数の名前 | 無し |
| `GMORN_TEST_RENDER_POSITION` | 描画テストの窓の位置 | `6000,6000` |

`GMORN_TEST_SILENT_ENV` は、作品側で主バスを消すために使う。`--audio-driver Dummy` と違って再生位置は進むので、音が鳴っているかどうかを見るテストはそのまま通る。

`GMORN_TEST_TIME_SCALE` はヘッドレスだけを早送りする。アニメーション途中など実時間を検査するテストは、テスト側で `Engine.time_scale = 1.0` へ戻す。

### 手を入れる

`verify.sh` で台本そのものを確かめる。わざと通る／落ちるテストを一時プロジェクトで回し、「落ちるべきものが落ちる」ことを見る。

```
./verify.sh
```

## ライセンス

Unlicense（パブリックドメイン）。

## 工程を分けて実行する

CIから工程別に実行するときは `phase_runner.py` の `read_manifest`、`selected_manifest`、`run_manifest` を使えます。工程とsectionの対応は呼び出し側が指定し、一覧の `# phase: 名前` で検査を割り当てます。通常のランナーはこのコメントを読み飛ばします。

実行結果は検査名ごとの状態と診断行、およびランナーの終了コードで返します。終了コードと、期待した検査がすべて報告されたことを呼び出し側で確認してください。

部品のテストはこのリポジトリで `python3 -m unittest test_phase_runner` を実行します。
