# 原版锁存电路与 Mod 的性能对照

需要 Python 3 和 Factorio 2.1（已用官方 Linux Headless 2.1.25 验证）。Windows 可以使用 Steam 安装的 `factorio.exe`：

```powershell
py -3 .\tests\perf\run.py --factorio "C:\Program Files (x86)\Steam\steamapps\common\Factorio\bin\x64\factorio.exe"
```

安装路径不同就替换可执行文件路径。Linux Headless 示例：

```bash
python3 tests/perf/run.py --factorio ~/factorio/bin/x64/factorio
```

只跑一组或做快速验证：追加 `--case 64x8 --ticks 600 --runs 1`。正式对照用默认三轮，每轮 2400 tick。脚本使用临时游戏配置、临时 Mod 副本和测试存档，不读取或覆盖现有存档。

- `baseline`：只摆供电与常量信号源等公共设备，不跑补货逻辑。
- `native`：每路 5 个原版运算器。锁存条件为「库存 < 100，或者上一拍还在补货且库存 < 400」；两个算术运算器将传送带和齿轮库存折算到同一信号，两个判断运算器互斥输出齿轮或传送带配方。
- `mod`：每路 1 台库存补货运算器，使用相同的目标、阈值和库存信号。

每轮校验缺齿轮先补、原料够后切配方、达到上限清空输出、回落到阈值之间保持停止、跌破下限后重启。计时丢弃前 400 tick，统计稳定缺料工况的整张测试图耗时。刷新相位指每 20 tick 中 Mod 执行集中刷新的那拍；用同一相位也报告原版和基线。该用例不覆盖整座工厂、机器人供料或多目标多层配方链。
