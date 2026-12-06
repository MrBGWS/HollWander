# 水平流送与回归

F5 启动[流送整局](<../Prototype/prototype_streaming.tscn>)；[原有限地图](<../Prototype/prototype.tscn>)是其继承基场景，也可用作对照。[单人流送](<../../Tests/Streaming/Fixtures/streaming_lab.tscn>)和[双人地形](<../../Tests/Streaming/Fixtures/streaming_coop.tscn>)已移到 `Tests/Streaming/Fixtures/`，只供专项回归。

- 目标：两层原生连续 SDF 地形在同一物理世界内按玩家水平坐标加载；每层有独立内存编辑流。没有 32 米房间墙。近景半径可在检查器修改，默认 64 米。
- 左键长按挖掘、1 徒手、3 换镐；深挖时先检查下层落点附近是否就绪。远景只负责显示，不能当作实体地面。
- 双人版以实际 VoxelViewer 驱动驻留，主机维护两人的需求，客端只挂自己的观察器。编辑订阅按各玩家周围的 16m 数据柱筛选；[ColumnInterest](<column_interest.gd>) 是独立的 32m 逻辑柱验证工具。
- [完整流送方案](<../../../Docs/水平世界流送方案.md>)。

## 已通过的回归

| 测试入口 | 覆盖范围 |
| --- | --- |
| [原生区块](<../../Tests/Streaming/stream_core_test.tscn>) | 有符号边界、按需生成、碰撞、原生驱逐后精确恢复编辑。 |
| [分层观察器](<../../Tests/Streaming/stream_viewers_test.tscn>) | 独立驻留、下层预载及离开/换层后驱逐。 |
| [远景瓦片](<../../Tests/Streaming/test_far_terrain.tscn>) | 构建预算、换区、共享边界；使用 OpenGL 才会检查像素。 |
| [双端 ENet](<../../Tests/StreamingNet/README.md>) | 分区探索、重返旧区后精确同步、拒绝旧落点确认，以及挖穿后两端实际落到第二层。 |
| [整场 OpenGL](<../../Tests/StreamingVisual/README.md>) | 两处定点的远近覆盖、距离雾、128 米外裁切；不覆盖移动期间的瞬时过渡。 |
| [F5 双端整局](<../../Tests/Prototype/README.md>) | 从项目默认场景启动并检查整局。 |

## 双人菌木采集

用左键砍近处的菌木，靠近落下的木堆后按 E 拾取；HUD 显示木材数量。菌木是带碰撞的独立对象，不是木质体素。主机按楼层和区块记录耐久及拾取状态，树与木堆的场景对象可以卸载，但本局状态保留。用 [双端回归脚本](<../../Tests/StreamingNet/run_enet_test.ps1>) 加 `-Fungus` 验证砍伐、拾取和重返区块。

目前每层活动坐标范围每轴 ±4096 米，编辑和木材只保留当局；营地、敌人和原 F5 游戏循环未迁移。

### 营地接入时复用的边界

- **权威记录**：[采集账本](<Ecology/harvest_ledger.gd>) 的 `within(depth, columns)` 按楼层和 32 米柱返回独立快照，`wood(peer)` 只读。现有拾取在一次主机操作中清掉掉落并入账；营火应采用同样的提交边界，先确认位置和支撑，再一次性扣材、写入营地记录。当前没有扣材 API。
- **驻留显示**：[菌木驻留模块](<Ecology/stream_fungi.gd>) 的 `update_interest` 接收层局部坐标，`apply_state` 只接受更高版本。营地应另用主机分配的实体 ID，不占用菌木生成槽；离开兴趣区只释放场景节点，不能当作拆除，也不能把未加载的地面当成失去支撑。
- **联机**：[StreamingCoop](<streaming_coop.gd>) 按兴趣区下发当局记录。新营地先验收两个玩家看见同一营火、离开再返回还在、重复放置请求不重复扣材，再接正式制作界面。
