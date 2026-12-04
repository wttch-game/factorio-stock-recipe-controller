# Factorio 库存补货运算器

为 Factorio 2.1 提供一个电路设备。绿线读取物流库存，红线输出当前配方。每个目标可设置补货下限和上限，缺少可制造的原料时先输出原料配方。

在 Windows 上运行 `.\Install-StockRecipeController.ps1` 即可打包并安装至 Factorio 的模组目录。使用 `-ModsDirectory` 可指定其他安装位置。

[接线和配方选择说明](stock-recipe-controller/README.md)

[蓝箱自动供料和退料](stock-recipe-controller/README.md#蓝箱自动供料和退料)

## 性能回归

[原版锁存电路与 Mod 的对照脚本](tests/perf/README.md)可在本地 Factorio 2.1 上复跑，不使用现有存档。
