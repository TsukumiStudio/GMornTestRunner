#!/bin/bash
# 一時の最小プロジェクトで、わざと通る／落ちるテストを回す。
# 「落ちるべきものが落ちる」を見ないと、判定が甘い側へ壊れたときに気付けない。
set -u

runner_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT

mkdir -p "$work_dir/tests"
# 主場面が無いと起動確認の Godot が待ち続けるので、空でも1つ置く。
cat > "$work_dir/main.tscn" <<'SCENE'
[gd_scene format=3]

[node name="Main" type="Node"]
SCENE

cat > "$work_dir/project.godot" <<'PROJECT'
config_version=5

[application]

config/name="GMornTestRunner Verify"
run/main_scene="res://main.tscn"
config/features=PackedStringArray("4.7")
PROJECT

# 通るテスト。
cat > "$work_dir/tests/good_test.gd" <<'GD'
extends SceneTree

func _initialize() -> void:
	print("GOOD TEST: PASS")
	quit(0)
GD

# ヘッドレスの時間倍率をGodot標準の引数へ渡せる。
cat > "$work_dir/tests/time_scale_test.gd" <<'GD'
extends SceneTree

func _initialize() -> void:
	assert(is_equal_approx(Engine.time_scale, 4.0))
	print("TIME SCALE TEST: PASS")
	quit(0)
GD

# 指定した言語がテストの起動直後から有効になる。
cat > "$work_dir/tests/language_test.gd" <<'GD'
extends SceneTree

func _initialize() -> void:
	assert(TranslationServer.get_locale() == "es")
	print("LANGUAGE TEST: PASS")
	quit(0)
GD

# 印は出すが、実行時エラーも出るテスト。落ちなければならない。
cat > "$work_dir/tests/noisy_test.gd" <<'GD'
extends SceneTree

func _initialize() -> void:
	print("SCRIPT ERROR: わざと出している")
	print("NOISY TEST: PASS")
	quit(0)
GD

# 印を出さずに終わるテスト。落ちなければならない。
cat > "$work_dir/tests/silent_test.gd" <<'GD'
extends SceneTree

func _initialize() -> void:
	quit(0)
GD

# 後始末の枠に置くテスト。最後に回る。
cat > "$work_dir/tests/cleanup_test.gd" <<'GD'
extends SceneTree

func _initialize() -> void:
	print("CLEANUP TEST: PASS")
	quit(0)
GD

# 2本が同時に起動しなければ通らない。各プロセスのHOME/XDGも書き出す。
cat > "$work_dir/tests/parallel_a_test.gd" <<'GD'
extends SceneTree

func _initialize() -> void:
	FileAccess.open("res://parallel_a.ready", FileAccess.WRITE).close()
	var env := FileAccess.open("res://parallel_a.env", FileAccess.WRITE)
	env.store_string(OS.get_environment("HOME") + "|" + OS.get_environment("XDG_DATA_HOME"))
	var deadline := Time.get_ticks_msec() + 3000
	while not FileAccess.file_exists("res://parallel_b.ready") and Time.get_ticks_msec() < deadline:
		OS.delay_msec(10)
	assert(FileAccess.file_exists("res://parallel_b.ready"))
	print("PARALLEL A TEST: PASS")
	quit(0)
GD

cat > "$work_dir/tests/parallel_b_test.gd" <<'GD'
extends SceneTree

func _initialize() -> void:
	FileAccess.open("res://parallel_b.ready", FileAccess.WRITE).close()
	var env := FileAccess.open("res://parallel_b.env", FileAccess.WRITE)
	env.store_string(OS.get_environment("HOME") + "|" + OS.get_environment("XDG_DATA_HOME"))
	var deadline := Time.get_ticks_msec() + 3000
	while not FileAccess.file_exists("res://parallel_a.ready") and Time.get_ticks_msec() < deadline:
		OS.delay_msec(10)
	assert(FileAccess.file_exists("res://parallel_a.ready"))
	print("PARALLEL B TEST: PASS")
	quit(0)
GD

# timeout後にGodotプロセスが残っていないことを確認する。
cat > "$work_dir/tests/hang_test.gd" <<'GD'
extends SceneTree

func _initialize() -> void:
	var pid_file := FileAccess.open("res://hang.pid", FileAccess.WRITE)
	pid_file.store_string(str(OS.get_process_id()))
	pid_file.close()
	while true:
		OS.delay_msec(100)
GD

export GMORN_TEST_PROJECT="$work_dir"
failed=0

check() {
	local label="$1" expected="$2" actual="$3"
	if [ "$expected" = "$actual" ]; then
		printf '  %-34s OK\n' "$label"
	else
		printf '  %-34s 期待=%s 実際=%s\n' "$label" "$expected" "$actual"
		failed=$((failed + 1))
	fi
}

cleanup_failure_logs() {
	local output="$1" log_dir tmp_root="${TMPDIR:-/tmp}"
	while [ "${tmp_root%/}" != "$tmp_root" ]; do tmp_root=${tmp_root%/}; done
	log_dir=$(printf '%s\n' "$output" | sed -n 's/^ログ: //p' | tail -1)
	case "$log_dir" in
		"$tmp_root"/gmorn-test-run.*) rm -rf -- "$log_dir" ;;
	esac
}

# 通るものだけを並べたら成功で終わる。
cat > "$work_dir/tests/tests.conf" <<'CONF'
[headless]
good

[cleanup]
cleanup
CONF
output=$("$runner_dir/run_tests.sh" headless 2>&1)
check "通るものだけなら成功" 0 $?
printf '%s' "$output" | grep -q "すべて成功" || { echo "  「すべて成功」が出ない"; failed=$((failed + 1)); }
printf '%s' "$output" | grep -q "後始末" || { echo "  後始末の枠が回っていない"; failed=$((failed + 1)); }
printf '%s' "$output" | grep -q "並列数: 4" || { echo "  既定の並列数が4ではない"; failed=$((failed + 1)); }

cat > "$work_dir/tests/tests.conf" <<'CONF'
[headless]
language
CONF
output=$(GMORN_TEST_LANGUAGE=es "$runner_dir/run_tests.sh" headless 2>&1)
check "指定した言語でテストを起動" 0 $?
cleanup_failure_logs "$output"

# 指定した時間倍率がヘッドレスのGodotへ渡る。
cat > "$work_dir/tests/tests.conf" <<'CONF'
[headless]
time_scale
CONF
GMORN_TEST_TIME_SCALE=4 "$runner_dir/run_tests.sh" headless >/dev/null 2>&1
check "時間倍率をGodotへ渡す" 0 $?

# --jobsで本当に同時実行され、HOME/XDG_DATA_HOMEが分かれている。
cat > "$work_dir/tests/tests.conf" <<'CONF'
[headless]
parallel_a
parallel_b
CONF
output=$(GMORN_TEST_JOBS=1 "$runner_dir/run_tests.sh" --jobs 2 headless 2>&1)
check "--jobs 2で同時実行する" 0 $?
printf '%s' "$output" | grep -q "並列数: 2" || { echo "  --jobsが環境変数より優先されていない"; failed=$((failed + 1)); }
env_a=$(cat "$work_dir/parallel_a.env")
env_b=$(cat "$work_dir/parallel_b.env")
[ "$env_a" != "$env_b" ] || { echo "  HOME/XDG_DATA_HOMEが分離されていない"; failed=$((failed + 1)); }

# TMPDIRの末尾が / でも、各テストのHOMEに // を作らない。macOSの既定はこの形で、
# // を含む保存先ではGodotがシェーダーキャッシュを作れず描画テストが ERROR で落ちる。
cat > "$work_dir/tests/home_path_test.gd" <<'GD'
extends SceneTree

func _initialize() -> void:
	if OS.get_environment("HOME").contains("//"):
		push_error("HOME contains //: " + OS.get_environment("HOME"))
		quit(1)
		return
	print("HOME PATH TEST: PASS")
	quit(0)
GD
cat > "$work_dir/tests/tests.conf" <<'CONF'
[headless]
home_path
CONF
output=$(TMPDIR="${TMPDIR:-/tmp}/" "$runner_dir/run_tests.sh" headless 2>&1)
check "TMPDIR末尾の/でHOMEに//を作らない" 0 $?
cleanup_failure_logs "$output"

# 印が出ていても実行時エラーがあれば落ちる。
cat > "$work_dir/tests/tests.conf" <<'CONF'
[headless]
good
noisy
CONF
output=$("$runner_dir/run_tests.sh" headless 2>&1)
check "印が出ていてもエラーなら落ちる" 1 $?
cleanup_failure_logs "$output"

# assert以外のスクリプトエラーも、時間切れまで待たずに打ち切る。
cat > "$work_dir/tests/broken_test.gd" <<'GD'
extends SceneTree
func _initialize() -> void:
	var empty: Variant = {}
	print(empty.missing)
GD
cat > "$work_dir/tests/tests.conf" <<'CONF'
[headless]
broken
CONF
output=$(GMORN_TEST_TIMEOUT=8 "$runner_dir/run_tests.sh" headless 2>&1)
check "スクリプトエラーなら即座に落ちる" 1 $?
printf '%s' "$output" | grep -q "失敗(exit=1)" || { echo "  スクリプトエラーを時間切れまで待っている"; failed=$((failed + 1)); }
cleanup_failure_logs "$output"

# 印が出なければ落ちる。
cat > "$work_dir/tests/tests.conf" <<'CONF'
[headless]
silent
CONF
output=$("$runner_dir/run_tests.sh" headless 2>&1)
check "印が無ければ落ちる" 1 $?
cleanup_failure_logs "$output"

# 無い名前は落ちる。黙って読み飛ばすと、消したテストに気付けない。
cat > "$work_dir/tests/tests.conf" <<'CONF'
[headless]
missing
CONF
output=$("$runner_dir/run_tests.sh" headless 2>&1)
check "無い名前は落ちる" 1 $?
printf '%s' "$output" | grep -q "見つからない" || { echo "  見つからない旨が出ない"; failed=$((failed + 1)); }
cleanup_failure_logs "$output"

# timeoutを終了コードへ反映し、対象Godotを回収する。
cat > "$work_dir/tests/tests.conf" <<'CONF'
[headless]
hang
CONF
output=$(GMORN_TEST_TIMEOUT=1 "$runner_dir/run_tests.sh" headless 2>&1)
check "時間切れなら落ちる" 1 $?
printf '%s' "$output" | grep -q "時間切れ(1s)" || { echo "  時間切れの表示が無い"; failed=$((failed + 1)); }
hang_pid=$(cat "$work_dir/hang.pid")
if kill -0 "$hang_pid" 2>/dev/null; then
	echo "  時間切れのGodotが残っている(pid=$hang_pid)"
	failed=$((failed + 1))
fi
cleanup_failure_logs "$output"

# テストが起こした孫が固まっても、時間切れで孫ごと止めて先へ進む。
# 孫が出力の口を握ったまま残ると、一式が終わらず待ち続ける。
cat > "$work_dir/tests/grandchild_hang_test.gd" <<'GD'
extends SceneTree

func _initialize() -> void:
	var pid_path := ProjectSettings.globalize_path("res://grandchild.pid")
	var output: Array = []
	OS.execute("/bin/sh", ["-c", "echo $$ > '%s'; exec sleep 300" % pid_path], output, true)
	print("GRANDCHILD HANG TEST: PASS")
	quit(0)
GD
cat > "$work_dir/tests/tests.conf" <<'CONF'
[headless]
grandchild_hang
CONF
started=$(date +%s)
output=$(GMORN_TEST_TIMEOUT=2 "$runner_dir/run_tests.sh" headless 2>&1)
status=$?
elapsed=$(( $(date +%s) - started ))
check "孫が固まっても時間切れで落ちる" 1 $status
[ "$elapsed" -lt 30 ] || { echo "  孫が残って一式が終わらない(${elapsed}s)"; failed=$((failed + 1)); }
grand_pid=$(cat "$work_dir/grandchild.pid" 2>/dev/null)
if [ -n "$grand_pid" ] && kill -0 "$grand_pid" 2>/dev/null; then
	echo "  時間切れのあとも孫が残っている(pid=$grand_pid)"
	kill "$grand_pid" 2>/dev/null
	failed=$((failed + 1))
fi
cleanup_failure_logs "$output"

# 描画の枠はヘッドレスでは回らない。
cat > "$work_dir/tests/tests.conf" <<'CONF'
[headless]
good

[render_parallel]
silent
[render]
silent
CONF
"$runner_dir/run_tests.sh" headless >/dev/null 2>&1
check "描画の枠は既定で回らない" 0 $?

# 描画の起動手順だけをヘッドレスで代行し、窓を開かずに分離と逐次実行を確認する。
cat > "$work_dir/headless-godot" <<'SH'
#!/bin/bash
if [[ " $* " != *" --headless "* ]]; then
	case "$(uname -s)" in
		Darwin) userdata="$HOME/Library/Application Support/Godot/app_userdata/GMornTestRunner Verify" ;;
		*) userdata="$XDG_DATA_HOME/godot/app_userdata/GMornTestRunner Verify" ;;
	esac
	[ -d "$userdata" ] || { echo "ERROR: 描画前の保存先が無い"; exit 1; }
fi
exec "$GMORN_VERIFY_GODOT" --headless "$@"
SH
chmod +x "$work_dir/headless-godot"
cat > "$work_dir/tests/render_a_test.gd" <<'GD'
extends SceneTree

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	assert(DirAccess.dir_exists_absolute(OS.get_user_data_dir()), "描画前の保存先が無い")
	assert(not FileAccess.file_exists("res://render.lock"), "描画テストが同時実行された")
	FileAccess.open("res://render.lock", FileAccess.WRITE).close()
	await create_timer(0.5).timeout
	DirAccess.remove_absolute("res://render.lock")
	print("RENDER SETUP TEST: PASS")
	quit(0)
GD
cp "$work_dir/tests/render_a_test.gd" "$work_dir/tests/render_b_test.gd"
cat > "$work_dir/tests/tests.conf" <<'CONF'
[render]
render_a
render_b
CONF
output=$(GMORN_VERIFY_GODOT="${GODOT_BIN:-$(command -v godot)}" GODOT_BIN="$work_dir/headless-godot" \
	GMORN_TEST_TIMEOUT=8 "$runner_dir/run_tests.sh" --jobs 2 render 2>&1)
check "描画前に保存先を作り、描画を逐次実行する" 0 $?
printf '%s\n' "$output"
cleanup_failure_logs "$output"

# 4本すべてが同時起動しないと通らず、逐次組は4本の終了後だけ通る。
for index in 0 1 2 3; do
cat > "$work_dir/tests/render_parallel_${index}_test.gd" <<GD
extends SceneTree
func _initialize() -> void:
	FileAccess.open("res://render_${index}.ready", FileAccess.WRITE).close()
	var deadline := Time.get_ticks_msec() + 3000
	for other in 4:
		while not FileAccess.file_exists("res://render_%d.ready" % other) and Time.get_ticks_msec() < deadline:
			OS.delay_msec(10)
		assert(FileAccess.file_exists("res://render_%d.ready" % other), "4並列になっていない")
	FileAccess.open("res://render_${index}.done", FileAccess.WRITE).close()
	print("RENDER PARALLEL TEST: PASS")
	quit(0)
GD
done
cat > "$work_dir/tests/render_exclusive_test.gd" <<'GD'
extends SceneTree
func _initialize() -> void:
	for other in 4:
		assert(FileAccess.file_exists("res://render_%d.done" % other), "逐次組が並列組より先に始まった")
	print("RENDER EXCLUSIVE TEST: PASS")
	quit(0)
GD
cat > "$work_dir/tests/tests.conf" <<'CONF'
[render_parallel]
render_parallel_0
render_parallel_1
render_parallel_2
render_parallel_3
[render]
render_exclusive
render_a
render_b
CONF
output=$(GMORN_VERIFY_GODOT="${GODOT_BIN:-$(command -v godot)}" GODOT_BIN="$work_dir/headless-godot" \
	GMORN_TEST_RENDER_JOBS=4 GMORN_TEST_TIMEOUT=8 "$runner_dir/run_tests.sh" render 2>&1)
check "描画4並列の完了後に逐次組を回す" 0 $?
for name in render_parallel_0 render_parallel_1 render_parallel_2 render_parallel_3 render_exclusive; do
	printf '%s' "$output" | grep -q "$name .*OK" || { echo "  未実行: $name"; failed=$((failed + 1)); }
done
cleanup_failure_logs "$output"
GMORN_TEST_RENDER_JOBS=0 "$runner_dir/run_tests.sh" render >/dev/null 2>&1
check "描画並列数0を拒否する" 1 $?

# 書き付けが無ければ、黙って0件成功にせず落ちる。
rm -f "$work_dir/tests/tests.conf"
"$runner_dir/run_tests.sh" headless >/dev/null 2>&1
check "書き付けが無ければ落ちる" 1 $?

# 印の言葉と置き場は差し替えられる。
mkdir -p "$work_dir/spec"
cat > "$work_dir/spec/thing.spec.gd" <<'GD'
extends SceneTree

func _initialize() -> void:
	print("=== ALL GREEN ===")
	quit(0)
GD
cat > "$work_dir/spec/tests.conf" <<'CONF'
[headless]
thing
CONF
GMORN_TEST_DIR=spec GMORN_TEST_SUFFIX=.spec.gd GMORN_TEST_MARKER="ALL GREEN" \
	"$runner_dir/run_tests.sh" headless >/dev/null 2>&1
check "置き場と印を差し替えられる" 0 $?

if [ "$failed" -ne 0 ]; then
	echo "GMORN TEST RUNNER VERIFY: 失敗 ${failed}件"
	exit 1
fi
echo "GMORN TEST RUNNER VERIFY: PASS"
