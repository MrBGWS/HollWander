# HoleWander 角色 Blender 白模源

- [holewander_character.blend](<holewander_character.blend>)：8 个独立网格，分件命名，Bevel 仍可编辑。Blender 中 +Z 向上、−Y 向前，单位为米。默认场景参考物已隐藏、不在 GLB 内。
- [holewander_character.glb](<holewander_character.glb>)：同一套 8 个网格，glTF 2.0，含头、身体、菌帽、胸前件、背后件、左右靴和独立弹体。横向包围盒 0.90 米，脚到底为 0，角色顶约 1.513 米。弹体在文件内单独命名，不能把它当成角色装饰。
- Godot 游戏默认仍用 [彩色可替换白模](<../../HoleWander/Prefab/Prototype/Character/character_visual.tscn>)；导入 Blender 导出的 GLB 后，选中所需单件，按[槽位说明](<../../HoleWander/Prefab/Prototype/Character/README.md>)替换，不修改碰撞体、镜头或游玩脚本。

白模验收：Blender Blockout 逐件检查 8/8，无非流形边、松散点或零面积面；使用 Workbench 实看形体。身体、头、菌帽与靴有意相接或浅重叠；没有把白模作为最终角色美术或做绑定验收。

| 资产 | 字节数 | MD5 |
|---|---:|---|
| [Blender](<holewander_character.blend>) | 113489 | `cfe7b6c7502e31d3408409ceb5f07c0d` |
| [GLB](<holewander_character.glb>) | 114592 | `264cc194aeab5fe2813ad410c07c2b97` |
