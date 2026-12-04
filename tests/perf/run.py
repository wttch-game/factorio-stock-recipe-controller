"""在 Factorio 2.1 中比较原版反馈锁存链与库存补货 Mod。只使用 Python 标准库。"""

import argparse
import json
from pathlib import Path
import re
import shutil
from statistics import mean, median, quantiles
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
MOD = HERE.parents[1] / "stock-recipe-controller"
CASES = {"64x8": (64, 8), "200x4": (200, 4)}
MODES = ("baseline", "native", "mod")
TIMING = re.compile(r"t(\d+),(\d+),")
WARMUP = 400  # 301 tick 前完成状态切换和断言；之后多留一段稳定时间。


def run_factorio(exe, config, mods, *args):
    result = subprocess.run(
        [str(exe), "--config", str(config), "--mod-directory", str(mods), *args],
        cwd=config.parent,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        encoding="utf-8",
        errors="replace",
        timeout=300,
    )
    if result.returncode:
        tail = "\n".join(result.stdout.splitlines()[-30:])
        raise RuntimeError(f"Factorio 退出码 {result.returncode}：\n{tail}")
    return result.stdout


def samples(log, ticks, runs):
    """逐轮核对采样完整性；wholeUpdate 的原始时间单位为纳秒。"""
    groups = []
    for line in log.splitlines():
        match = TIMING.fullmatch(line)
        if not match:
            continue
        tick = int(match[1])
        if tick == 0:
            groups.append([])
        if not groups or tick != len(groups[-1]):
            raise RuntimeError(f"计时输出缺失或顺序不正确：{line}")
        groups[-1].append(int(match[2]) / 1_000_000)
    if len(groups) != runs or any(len(group) != ticks for group in groups):
        raise RuntimeError("计时输出不完整，检查 Factorio 版本及 wholeUpdate 参数。")
    steady = [group[WARMUP:] for group in groups]
    refresh = [x for group in steady for i, x in enumerate(group, WARMUP) if i % 20 == 0]
    flat = [x for group in steady for x in group]
    return (
        median(mean(group) for group in steady),
        median(refresh),
        quantiles(flat, n=100, method="inclusive")[98],
    )


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--factorio", type=Path, required=True, help="Factorio 2.1 可执行文件路径")
    p.add_argument("--data", type=Path, help="可选：含 base/ 的 Factorio data 目录")
    p.add_argument("--case", action="append", choices=CASES, help="可重复，默认跑两个规模")
    p.add_argument("--ticks", type=int, default=2400)
    p.add_argument("--runs", type=int, default=3)
    args = p.parse_args()
    exe = args.factorio.expanduser().resolve()
    if not exe.is_file():
        p.error(f"找不到 Factorio 可执行文件：{exe}")
    data = (args.data or exe.parents[2] / "data").expanduser().resolve()
    if not (data / "base").is_dir():
        p.error(f"找不到 Factorio data/base：{data}，请用 --data 指定。")
    if args.ticks < WARMUP + 20 or args.runs < 1:
        p.error(f"--ticks 最小为 {WARMUP + 20}，--runs 最小为 1。")

    manifest = json.loads((MOD / "info.json").read_text(encoding="utf-8"))
    fixture = (HERE / "stock_latch.lua").read_text(encoding="utf-8")
    print("规模 / 工况     平均 ms/tick   刷新相位中位数   P99 ms", flush=True)
    with tempfile.TemporaryDirectory(prefix="stock-recipe-perf-") as tmp:
        workspace = Path(tmp)
        config = workspace / "config.ini"
        # 使用独立配置和 write-data，避免触碰 Steam 安装目录或玩家存档。
        config.write_text(
            f"[path]\nread-data={data.as_posix()}\nwrite-data={workspace.as_posix()}\n",
            encoding="utf-8",
        )
        for case in args.case or CASES:
            units, signals = CASES[case]
            for mode in MODES:
                prefix = f"{case}-{mode}"
                mods = workspace / f"{prefix}-mods"
                copy = mods / f"{manifest['name']}_{manifest['version']}"
                shutil.copytree(MOD, copy)
                staged = fixture.replace("__MODE__", mode).replace("__UNITS__", str(units))
                staged = staged.replace("__COUNT__", str(signals))
                with (copy / "control.lua").open("a", encoding="utf-8", newline="\n") as code:
                    code.write("\n" + staged)
                save = workspace / f"{prefix}.zip"
                run_factorio(exe, config, mods, "--create", str(save), "--map-gen-seed", "123")
                output = run_factorio(
                    exe, config, mods, "--benchmark", str(save),
                    "--benchmark-runs", str(args.runs), "--benchmark-ticks", str(args.ticks),
                    "--benchmark-verbose", "wholeUpdate",
                )
                proof = f"VERIFIED {mode} x{units} signals {signals} five states"
                if output.count(proof) != args.runs:
                    raise RuntimeError(f"{prefix} 未通过每轮锁存和配方验证。")
                avg, refresh, p99 = samples(output, args.ticks, args.runs)
                print(f"{prefix:17} {avg:10.3f} {refresh:13.3f} {p99:12.3f}", flush=True)


if __name__ == "__main__":
    main()
