from docx import Document
from docx.shared import Inches, Pt, Cm, RGBColor
from docx.enum.text import WD_ALIGN_PARAGRAPH
from docx.enum.table import WD_TABLE_ALIGNMENT
from docx.oxml.ns import qn
from docx.oxml import OxmlElement
import datetime

doc = Document()

# ============================================================
# 页面设置
# ============================================================
for section in doc.sections:
    section.top_margin = Cm(2.5)
    section.bottom_margin = Cm(2.5)
    section.left_margin = Cm(2.5)
    section.right_margin = Cm(2.5)

# ============================================================
# 样式定义
# ============================================================
style = doc.styles['Normal']
font = style.font
font.name = '微软雅黑'
font.size = Pt(11)
style.element.rPr.rFonts.set(qn('w:eastAsia'), '微软雅黑')
style.paragraph_format.space_after = Pt(6)
style.paragraph_format.line_spacing = 1.5

# 辅助函数
def set_cell_shading(cell, color):
    """设置单元格背景色"""
    shading_elm = OxmlElement('w:shd')
    shading_elm.set(qn('w:fill'), color)
    shading_elm.set(qn('w:val'), 'clear')
    cell._tc.get_or_add_tcPr().append(shading_elm)

def add_styled_heading(text, level, color=None):
    heading = doc.add_heading(text, level=level)
    for run in heading.runs:
        run.font.name = '微软雅黑'
        run._element.rPr.rFonts.set(qn('w:eastAsia'), '微软雅黑')
        if color:
            run.font.color.rgb = color
    return heading

def add_para(text, bold=False, italic=False, size=None, color=None, alignment=None):
    p = doc.add_paragraph()
    run = p.add_run(text)
    run.font.name = '微软雅黑'
    run._element.rPr.rFonts.set(qn('w:eastAsia'), '微软雅黑')
    run.bold = bold
    run.italic = italic
    if size:
        run.font.size = size
    if color:
        run.font.color.rgb = color
    if alignment is not None:
        p.alignment = alignment
    return p

def add_bullet(text, level=0):
    p = doc.add_paragraph(text, style='List Bullet')
    p.paragraph_format.left_indent = Cm(1.2 + level * 1.0)
    for run in p.runs:
        run.font.name = '微软雅黑'
        run._element.rPr.rFonts.set(qn('w:eastAsia'), '微软雅黑')
        run.font.size = Pt(11)
    return p

def add_table_with_style(headers, rows, col_widths=None):
    table = doc.add_table(rows=1 + len(rows), cols=len(headers))
    table.style = 'Light Grid Accent 1'
    table.alignment = WD_TABLE_ALIGNMENT.CENTER

    # Header
    for i, header in enumerate(headers):
        cell = table.rows[0].cells[i]
        cell.text = ''
        p = cell.paragraphs[0]
        run = p.add_run(header)
        run.bold = True
        run.font.size = Pt(10)
        run.font.name = '微软雅黑'
        run._element.rPr.rFonts.set(qn('w:eastAsia'), '微软雅黑')
        p.alignment = WD_ALIGN_PARAGRAPH.CENTER

    # Data
    for r, row in enumerate(rows):
        for c, val in enumerate(row):
            cell = table.rows[r + 1].cells[c]
            cell.text = ''
            p = cell.paragraphs[0]
            run = p.add_run(str(val))
            run.font.size = Pt(10)
            run.font.name = '微软雅黑'
            run._element.rPr.rFonts.set(qn('w:eastAsia'), '微软雅黑')

    if col_widths:
        for i, width in enumerate(col_widths):
            for row in table.rows:
                row.cells[i].width = Cm(width)

    doc.add_paragraph()  # spacing
    return table

# ============================================================
# 封面
# ============================================================
for _ in range(6):
    doc.add_paragraph()

title = doc.add_paragraph()
title.alignment = WD_ALIGN_PARAGRAPH.CENTER
run = title.add_run('洞行者')
run.font.size = Pt(36)
run.font.name = '微软雅黑'
run._element.rPr.rFonts.set(qn('w:eastAsia'), '微软雅黑')
run.font.color.rgb = RGBColor(0x1A, 0x47, 0x8A)
run.bold = True

doc.add_paragraph()

en_title = doc.add_paragraph()
en_title.alignment = WD_ALIGN_PARAGRAPH.CENTER
run = en_title.add_run('HoleWander')
run.font.size = Pt(22)
run.font.name = '微软雅黑'
run.font.color.rgb = RGBColor(0x55, 0x55, 0x55)
run.italic = True

subtitle = doc.add_paragraph()
subtitle.alignment = WD_ALIGN_PARAGRAPH.CENTER
run = subtitle.add_run('—— 体素生存 × 战略建造 ——')
run.font.size = Pt(16)
run.font.name = '微软雅黑'
run._element.rPr.rFonts.set(qn('w:eastAsia'), '微软雅黑')
run.font.color.rgb = RGBColor(0x55, 0x55, 0x55)

doc.add_paragraph()
doc.add_paragraph()

meta = doc.add_paragraph()
meta.alignment = WD_ALIGN_PARAGRAPH.CENTER
run = meta.add_run(f'游戏策划案\n\n版本：v0.1\n日期：{datetime.date.today().strftime("%Y年%m月%d日")}\n开发引擎：Godot Engine\n开发模式：单人独立开发')
run.font.size = Pt(11)
run.font.name = '微软雅黑'
run._element.rPr.rFonts.set(qn('w:eastAsia'), '微软雅黑')
run.font.color.rgb = RGBColor(0x77, 0x77, 0x77)

doc.add_page_break()

# ============================================================
# 目录页
# ============================================================
add_styled_heading('目录', level=1, color=RGBColor(0x1A, 0x47, 0x8A))
toc_items = [
    '一、游戏概述',
    '二、核心玩法',
    '三、世界与地图设计',
    '四、建造系统',
    '五、资源与经济系统',
    '六、敌人与战斗系统',
    '七、成长与科技树',
    '八、关卡流程设计',
    '九、联机系统设计',
    '十、技术方案',
    '十一、美术与音频',
    '十二、开发规划',
    '十三、附录',
]
for item in toc_items:
    add_para(item, size=Pt(12))

doc.add_page_break()

# ============================================================
# 一、游戏概述
# ============================================================
add_styled_heading('一、游戏概述', level=1, color=RGBColor(0x1A, 0x47, 0x8A))

add_styled_heading('1.1 游戏简介', level=2)
add_para('《洞行者》是一款融合了《魔兽争霸》式战略建造与《英灵神殿》（Valheim）体素生存探索玩法的第三人称动作游戏。玩家在体素构成的世界中独自冒险，采集资源、建造生产建筑、发展军事力量。玩家仅操控自身角色进行战斗和探索，建筑生产出的友方单位将以AI形式自主行动，并可接受简单的战术指令。最终目标是在敌人领地中建造传送洞，跳入后进入下一张地图。')

add_styled_heading('1.2 核心特色', level=2)
add_bullet('体素世界探索：在精美的手工体素地图中自由探索，地图规模适中（穿越约2-4分钟）')
add_bullet('RTS式建造：像魔兽争霸一样建造兵营、工坊、防御塔等生产建筑，生产出的友方单位由AI自主行动')
add_bullet('AI指令指挥：友方单位自动战斗和巡逻，玩家可对其下达简单的战术指令（跟随/驻守/进攻）')
add_bullet('周期性敌人进攻：敌人以基地建筑群的形式存在，会周期性主动进攻玩家基地')
add_bullet('关卡式推进：每张地图有明确的通关目标——在敌人领地中建造传送洞，跳入后进入下一地图')
add_bullet('合作联机：支持多人合作游玩，共同建造、战斗和探索')

add_styled_heading('1.3 游戏类型', level=2)
add_table_with_style(
    ['属性', '描述'],
    [
        ['游戏类型', '体素生存建造 + AI指挥策略'],
        ['视角', '第三人称追尾视角'],
        ['平台', 'PC（Windows / macOS / Linux）'],
        ['引擎', 'Godot Engine 4.x'],
        ['游玩模式', '单人 / 多人合作（PvE）'],
        ['美术风格', '低多边形（Low-Poly）体素风格'],
        ['预计单局时长', '20 - 40 分钟 / 地图'],
    ],
    col_widths=[4, 12]
)

add_styled_heading('1.4 灵感来源', level=2)
add_table_with_style(
    ['游戏', '借鉴要素'],
    [
        ['《英灵神殿》(Valheim)', '体素世界、第三人称探索、建造系统理念、资源采集循环'],
        ['《魔兽争霸3》(Warcraft III)', '生产建筑体系、科技树、RTS式单位生产、建筑功能性划分'],
        ['《我的世界》(Minecraft)', '体素建造理念、方块式世界构成'],
        ['《兽人必须死》(Orcs Must Die!)', '塔防式敌人进攻波次、防御阵地构建'],
        ['《地狱潜者2》(Helldivers 2)', '合作PvE体验、周期性敌人压力'],
    ],
    col_widths=[5, 11]
)

doc.add_page_break()

# ============================================================
# 二、核心玩法
# ============================================================
add_styled_heading('二、核心玩法', level=1, color=RGBColor(0x1A, 0x47, 0x8A))

add_styled_heading('2.1 核心游戏循环', level=2)
add_para('游戏的核心循环遵循"采集→建造→战斗→推进"的节奏：')

# 用流程图文字描述
add_para('┌─────────────────────────────────────────────────────┐', size=Pt(9))
add_para('│  探索地图 → 采集资源 → 建造生产建筑 → 生产AI单位/装备 │', size=Pt(9))
add_para('│       ↑                                        ↓     │', size=Pt(9))
add_para('│  进入下一地图 ← 建造传送洞 ← 攻破敌方领地 ← 指挥AI反击│', size=Pt(9))
add_para('└─────────────────────────────────────────────────────┘', size=Pt(9))

add_styled_heading('2.2 玩法阶段分解', level=2)

add_para('阶段一：落地探索（0-5分钟）', bold=True)
add_bullet('玩家通过传送洞进入新地图，出生在地图边缘的安全区域')
add_bullet('使用探测器感知传送洞出口的大致方位和距离')
add_bullet('沿途收集基础资源（木材、石料、食物等）')
add_bullet('侦查敌方基地群的分布位置，规划进攻路线')

add_para('阶段二：建立基地（5-15分钟）', bold=True)
add_bullet('在地图安全区域选择合适位置建造主基地（城镇中心）')
add_bullet('建造资源收集建筑（伐木场、采矿场、农场）')
add_bullet('建造生产建筑（兵营、工坊、铁匠铺）')
add_bullet('建造防御建筑（箭塔、城墙、陷阱）')
add_bullet('开始训练AI战斗单位，为其配置指令（驻守基地或跟随探索）')

add_para('阶段三：对抗与推进（15-30分钟）', bold=True)
add_bullet('敌方基地周期性派出巡逻队/进攻波次攻击玩家基地')
add_bullet('玩家需要在防守与进攻之间做出选择')
add_bullet('逐步摧毁敌方外围建筑群，削弱敌方增援能力')
add_bullet('向地图中央的传送洞建造点推进')

add_para('阶段四：决战通关（30-40分钟）', bold=True)
add_bullet('攻入敌方核心领地，击败守卫传送洞建造点的Boss或精英敌人')
add_bullet('在指定的传送洞建造点消耗大量资源建造传送洞')
add_bullet('建造期间敌方会发动最后一波猛攻，需要全力防守')
add_bullet('传送洞建成后，跳入进入下一张地图')

add_styled_heading('2.3 友方AI单位与指挥系统', level=2)
add_para('玩家仅操控自身角色，通过建造生产建筑训练出的友方单位由AI自主行动。借鉴英灵神殿中随从的交互方式，玩家可对友方单位下达简单指令：')

add_table_with_style(
    ['指令', '效果', '使用场景'],
    [
        ['跟随 (Follow)', '单位跟随玩家移动，遇敌自动战斗', '日常探索、集结兵力'],
        ['驻守 (Hold)', '单位固定在当前位置，防守周边区域', '基地防御、守住关键路口'],
        ['进攻 (Attack)', '单位向指定目标点/建筑发起进攻', '主动出击、摧毁敌方建筑'],
        ['撤回 (Retreat)', '单位返回城镇中心待命', '兵力损失过大时撤退保存实力'],
    ],
    col_widths=[3.5, 7, 5.5]
)

add_bullet('指令下达方式：准星对准友方单位按指令键（默认F键轮盘选择指令），或对地面/敌人按指令键对全体单位下达区域指令')
add_bullet('AI行为逻辑：默认状态下单位在基地周围巡逻警戒；下达指令后按指令行动直至收到新指令；单位生命值过低时自动撤回城镇中心休整')
add_bullet('单位上限：玩家可拥有的友方单位总数受建筑等级和人口上限（食物供给）限制')
add_bullet('设计原则：单位AI力求简单可靠，不做复杂微操，让玩家专注于自身战斗和宏观决策')

add_styled_heading('2.4 玩家能力', level=2)
add_table_with_style(
    ['能力', '说明', '消耗'],
    [
        ['移动', 'WASD + 鼠标控制第三人称移动，支持跳跃、闪避翻滚', '体力'],
        ['采集', '使用工具采集树木、矿石、植物等资源', '体力'],
        ['建造', '打开建造菜单选择建筑，在指定位置放置', '资源材料'],
        ['战斗', '近战/远程攻击，支持轻攻击、重攻击、技能', '体力/魔力'],
        ['指挥', '对友方AI单位下达指令：跟随、驻守、进攻目标', '无'],
        ['探测', '使用探测器感应传送洞建造点的方向和距离', '无（冷却时间）'],
    ],
    col_widths=[3, 9.5, 3.5]
)

doc.add_page_break()

# ============================================================
# 三、世界与地图设计
# ============================================================
add_styled_heading('三、世界与地图设计', level=1, color=RGBColor(0x1A, 0x47, 0x8A))

add_styled_heading('3.1 地图规模', level=2)
add_bullet('单张地图尺寸：玩家从一端跑到另一端约需 2 - 4 分钟（实际移动速度）')
add_bullet('参考尺度：约 200m × 200m 到 400m × 400m 的游戏世界空间')
add_bullet('地图为方形或矩形，边缘由不可逾越的自然障碍（山脉、海洋）界定')
add_bullet('相比英灵神殿大幅缩小，确保内容密度高、跑图不枯燥')

add_styled_heading('3.2 地图制作方式', level=2)
add_para('推荐方案：手工制作 + 编辑器导出', bold=True)
add_para('')
add_para('采用手工制作地图而非程序化生成，原因如下：', bold=False)

add_table_with_style(
    ['方案', '优点', '缺点', '结论'],
    [
        ['手工制作（推荐）', '关卡设计精准、节奏可控、开发复杂度低、单人开发友好', '地图内容量有限、需要额外开发编辑器', '✅ 首选'],
        ['程序化生成', '内容丰富多变、重玩价值高', '调试困难、可能出现不可玩地图、开发工作量大', '❌ 不适合单人开发'],
        ['混合方案', '手工框架 + 随机点缀', '兼顾可控性与变化', '备选，后续版本考虑'],
    ],
    col_widths=[3, 5, 5, 3]
)

add_styled_heading('3.3 地图编辑器需求', level=2)
add_bullet('基于 Voxel Tools 的内置地形编辑能力，在Godot中开发独立的地图编辑场景')
add_bullet('地形编辑：利用 Voxel Tools 提供的雕刻工具（升高/降低/平滑/绘制纹理），直接在引擎内塑造地形')
add_bullet('实体配置：在编辑场景中放置标记节点，配置敌方基地位置、传送洞建造点、玩家出生点、资源分布区域')
add_bullet('导出格式：地形数据由 Voxel Tools 序列化保存，实体配置导出为 JSON 文件')
add_bullet('地图运行：游戏运行时加载 Voxel Tools 地形数据 + JSON 实体配置，实现编辑与运行分离')

add_styled_heading('3.4 地图元素构成', level=2)
add_table_with_style(
    ['元素类别', '具体内容', '数量/密度'],
    [
        ['地形', '体素构成的地表（草地、沙地、雪地、岩石等）', '覆盖全图'],
        ['资源点', '树木群、矿脉、草药、食物来源', '均匀分布，3-5个密集区'],
        ['敌方基地', '包含生产建筑和防御建筑的敌方建筑群', '3-5个基地群'],
        ['传送洞建造点', '地图中央偏敌方一侧的指定建造区域', '1个'],
        ['玩家出生点', '地图边缘的安全区域', '1-2个'],
        ['自然景观', '河流、山丘、洞穴、废墟等', '点缀分布'],
        ['中立生物', '野生动物（提供食物/材料）', '稀疏分布'],
    ],
    col_widths=[3.5, 8, 4.5]
)

add_styled_heading('3.5 多地图规划', level=2)
add_para('游戏计划包含多个主题地图，构成完整的关卡序列：')
add_table_with_style(
    ['序号', '地图名称（暂定）', '主题', '核心敌人', '特色资源'],
    [
        ['1', '翠绿草原', '平原/森林', '哥布林部落', '木材、基础矿石'],
        ['2', '荒芜矿坑', '山地/洞穴', '矮人亡灵', '铁矿、宝石'],
        ['3', '暗影沼泽', '沼泽/湿地', '沼泽怪物', '魔药材料、暗影石'],
        ['4', '烈焰火山', '火山/熔岩', '火焰恶魔', '黑曜石、烈焰核心'],
        ['5', '极寒冰原', '雪地/冰原', '冰霜巨人', '寒铁、永冻水晶'],
    ],
    col_widths=[1.5, 3, 2.5, 3, 6]
)

doc.add_page_break()

# ============================================================
# 四、建造系统
# ============================================================
add_styled_heading('四、建造系统', level=1, color=RGBColor(0x1A, 0x47, 0x8A))

add_styled_heading('4.1 设计理念', level=2)
add_bullet('简化英灵神殿的建造系统，去掉复杂的房屋结构、承重系统和美观建造')
add_bullet('借鉴魔兽争霸的建筑体系：每种建筑有明确的功能定位，生产出的单位由AI自主行动')
add_bullet('建筑是自动训练AI单位、研究科技、存储资源的场所')
add_bullet('建造使用网格对齐（Grid Snap），快速放置，操作简洁')

add_styled_heading('4.2 建筑分类', level=2)
add_table_with_style(
    ['类别', '建筑名称', '功能', '建造条件', '消耗资源'],
    [
        ['核心', '城镇中心', '主基地，解锁建造范围，提供基础资源存储', '无条件', '木材×50 石料×30'],
        ['资源', '伐木场', '入驻后自动生产木材', '靠近树林', '木材×15 石料×10'],
        ['资源', '采矿场', '入驻后自动生产石料/矿石', '靠近矿脉', '木材×15 石料×15'],
        ['资源', '农场', '入驻后自动生产食物', '平地', '木材×20'],
        ['资源', '仓库', '提升资源存储上限', '城镇中心', '木材×25 石料×20'],
        ['军事', '兵营', '训练近战AI士兵单位（自动出兵）', '城镇中心', '木材×30 石料×25'],
        ['军事', '靶场', '训练远程AI士兵单位（自动出兵）', '兵营', '木材×25 石料×30'],
        ['军事', '法师塔', '训练法术AI单位（自动出兵）', '城镇中心 Lv.2', '木材×40 魔晶×15'],
        ['军事', '铁匠铺', '研究武器/护甲升级，制造玩家装备', '兵营', '石料×35 铁矿×20'],
        ['防御', '木墙', '阻挡敌人通过的障碍物', '无条件', '木材×5 / 段'],
        ['防御', '箭塔', '自动攻击范围内敌人', '铁匠铺', '木材×30 石料×40'],
        ['防御', '陷阱', '地面陷阱，敌人踩中受伤害', '铁匠铺', '木材×10 铁矿×5'],
        ['特殊', '传送洞建造器', '在指定建造点建造传送洞', '击败Boss', '大量资源'],
    ],
    col_widths=[2, 3, 5.5, 3, 2.5]
)

add_styled_heading('4.3 建造规则', level=2)
add_bullet('建筑放置在网格上，自动对齐，不需要精确微调')
add_bullet('建筑物之间无承重限制，不需要地基/支柱等结构件')
add_bullet('建筑有建造范围限制——必须在已有建筑的一定范围内放置（类似RTS的建造范围）')
add_bullet('建筑可以随时拆除，返还50%的建造资源')
add_bullet('建筑可被敌人攻击摧毁，需要修理（消耗资源）')
add_bullet('暂不实现建筑旋转功能，减少开发复杂度')

doc.add_page_break()

# ============================================================
# 五、资源与经济系统
# ============================================================
add_styled_heading('五、资源与经济系统', level=1, color=RGBColor(0x1A, 0x47, 0x8A))

add_styled_heading('5.1 资源类型', level=2)
add_table_with_style(
    ['资源', '获取方式', '用途', '稀有度'],
    [
        ['木材', '砍伐树木 / 伐木场自动生产', '基础建筑材料', '普通'],
        ['石料', '采集岩石 / 采矿场自动生产', '建筑材料、防御建筑', '普通'],
        ['食物', '采集浆果/狩猎 / 农场自动生产', '维持单位、生产士兵消耗', '普通'],
        ['铁矿', '采集矿脉 / 采矿场高级产出', '武器护甲制造、高级建筑', '稀有'],
        ['魔晶', '击败精英敌人掉落 / 特定矿脉', '魔法建筑、法术单位', '稀有'],
        ['特殊材料', '每张地图特有的材料', '建造传送洞、特殊装备', '史诗'],
    ],
    col_widths=[2.5, 5.5, 5.5, 2.5]
)

add_styled_heading('5.2 资源采集方式', level=2)
add_bullet('手动采集：玩家使用工具直接采集（效率较低，但前期必须依赖）')
add_bullet('建筑自动生产：建造对应资源建筑后，周期性自动产出资源（效率高，需要保护建筑）')
add_bullet('战斗掉落：击败敌人获得资源（高风险高回报，后期主要来源之一）')
add_bullet('探索发现：地图上散布资源宝箱和特殊资源点')

add_styled_heading('5.3 经济平衡', level=2)
add_bullet('资源产出的节奏控制：前期紧张 → 中期稳定 → 后期充裕')
add_bullet('关键资源（铁矿、魔晶）在地图上限量分布，迫使玩家探索和进攻敌方领地')
add_bullet('传送洞建造需要大量全种类资源，确保玩家在通关前已充分发展')
add_bullet('联机时资源消耗按玩家数量动态调整（不按比例缩放，采用递减系数）')

doc.add_page_break()

# ============================================================
# 六、敌人与战斗系统
# ============================================================
add_styled_heading('六、敌人与战斗系统', level=1, color=RGBColor(0x1A, 0x47, 0x8A))

add_styled_heading('6.1 敌人设计原则', level=2)
add_bullet('敌人以"基地建筑群"的模式组织，而非随机散落')
add_bullet('每个敌方基地包含：核心建筑（兵营/巢穴）+ 防御建筑 + 巡逻单位')
add_bullet('AI行为：日常巡逻 → 检测到玩家 → 集结部队 → 周期性进攻')
add_bullet('敌方也会生产单位（有限产能），使其具备一定的"经济"概念')

add_styled_heading('6.2 敌人类型', level=2)
add_table_with_style(
    ['类型', '单位', '特点', '威胁等级'],
    [
        ['杂兵', '步兵/小怪', '数量多，生命低，基础近战攻击', '★☆☆'],
        ['远程', '弓箭手/投掷者', '远程攻击，生命低，站位靠后', '★★☆'],
        ['精英', '重甲兵/大型怪物', '生命高，伤害高，移速慢', '★★★'],
        ['特殊', '法师/萨满', '治疗友军、施加减益Buff', '★★★'],
        ['攻城', '攻城兽/投石机', '优先攻击建筑，对建筑伤害极高', '★★★★'],
        ['Boss', '地图首领', '极高生命和伤害，有特殊机制技能', '★★★★★'],
    ],
    col_widths=[2, 3.5, 6.5, 4]
)

add_styled_heading('6.3 敌方进攻机制', level=2)
add_para('周期性进攻（借鉴《兽人必须死》和塔防游戏的波次系统）：', bold=False)
add_bullet('倒计时机制：每个敌方基地独立计时，计时结束派出进攻波次')
add_bullet('波次强度递增：每波敌人的数量和种类逐步提升')
add_bullet('触发条件：玩家摧毁敌方建筑会立即触发一次报复性进攻')
add_bullet('传送洞建造期间：所有敌方基地进入疯狂进攻模式，波次频率大幅提升')
add_bullet('进攻路线：敌人沿预设路径前进（可被城墙/障碍物改变路线）')

add_styled_heading('6.4 战斗系统', level=2)
add_bullet('实时动作战斗，非锁定目标，使用碰撞检测')
add_bullet('玩家武器类型：剑（近战平衡）、斧（近战高伤慢速）、弓（远程）、法杖（魔法AOE）')
add_bullet('基础动作：轻攻击（连击）、重攻击（破防）、闪避（无敌帧）、格挡（减伤）')
add_bullet('体力系统：攻击、闪避、奔跑消耗体力，体力自动回复')
add_bullet('魔力系统：法术单位和特殊技能消耗魔力，魔力通过药水或建筑回复')

doc.add_page_break()

# ============================================================
# 七、成长与科技树
# ============================================================
add_styled_heading('七、成长与科技树', level=1, color=RGBColor(0x1A, 0x47, 0x8A))

add_styled_heading('7.1 科技树设计', level=2)
add_para('采用类魔兽争霸的线性科技树，建筑解锁依赖前置建筑：')

add_table_with_style(
    ['层级', '解锁建筑', '解锁能力', '前置条件'],
    [
        ['Tier 0', '城镇中心', '建造范围解锁、基础存储', '开局自带'],
        ['Tier 1', '伐木场、采矿场、农场、仓库', '资源自动化生产', '城镇中心'],
        ['Tier 1', '木墙', '基础防御', '无条件'],
        ['Tier 2', '兵营', '训练近战AI士兵', '城镇中心'],
        ['Tier 2', '铁匠铺', '武器/护甲升级研究，玩家装备制造', '兵营'],
        ['Tier 2', '箭塔、陷阱', '自动防御', '铁匠铺'],
        ['Tier 3', '靶场', '训练远程AI士兵', '兵营'],
        ['Tier 3', '法师塔', '训练法术AI单位', '城镇中心 Lv.2 + 铁匠铺'],
        ['Tier 4', '传送洞建造器', '建造传送洞通关', '击败地图Boss'],
    ],
    col_widths=[2, 4, 5, 5]
)

add_styled_heading('7.2 建筑升级', level=2)
add_bullet('城镇中心可升级至Lv.3，每级提升建造范围和资源存储上限')
add_bullet('资源建筑可升级，提升自动产出效率（Lv.1 → Lv.2 → Lv.3）')
add_bullet('军事建筑升级提升可生产单位的种类和等级')
add_bullet('防御建筑升级提升攻击力和耐久度')
add_bullet('升级消耗资源和时间，升级期间建筑无法使用')

add_styled_heading('7.3 玩家装备成长', level=2)
add_bullet('武器等级：木制 → 石制 → 铁制 → 魔法 → 传说（每张地图对应材料等级）')
add_bullet('护甲等级：同上，提供伤害减免')
add_bullet('装备在铁匠铺中消耗资源制造')
add_bullet('特殊装备：每张地图的Boss掉落独特装备图纸')

doc.add_page_break()

# ============================================================
# 八、关卡流程设计
# ============================================================
add_styled_heading('八、关卡流程设计', level=1, color=RGBColor(0x1A, 0x47, 0x8A))

add_styled_heading('8.1 传送洞建造点设计', level=2)
add_para('传送洞的建造位置是关卡设计的关键约束。当前采用"固定建造点"方案：')
add_bullet('每张地图有且仅有1个传送洞建造点（固定位置）')
add_bullet('建造点位于敌方核心领地，被最强大的敌方基地群环绕')
add_bullet('玩家无法在其他位置建造传送洞——必须在敌方领地中突破防线')
add_bullet('设计理由：强制玩家与敌人正面交锋，避免"偷鸡"通关')

add_styled_heading('8.2 探测玩法', level=2)
add_bullet('玩家携带"探测器"道具（开局获得，不可丢弃）')
add_bullet('使用探测器可获知当前距离传送洞建造点的直线距离')
add_bullet('探测器UI：屏幕上方显示距离数值 + 模糊方向指示（冷/暖色调渐变）')
add_bullet('越靠近建造点，探测信号越强（UI颜色从蓝色渐变为红色）')
add_bullet('探测有冷却时间（约10秒），防止玩家一直使用而忽略探索')
add_bullet('扩展想法：敌人巡逻队会干扰探测信号，靠近敌人时信号紊乱')

add_styled_heading('8.3 单局流程时间线', level=2)
add_table_with_style(
    ['时间', '阶段', '玩家行为', '敌方行为'],
    [
        ['0:00-3:00', '落地探索', '采集基础资源，探测方向', '日常巡逻'],
        ['3:00-8:00', '建立基地', '建造核心建筑，开始资源生产', '第一波小规模试探攻击'],
        ['8:00-15:00', '发展军备', '升级科技，训练AI部队，下达指令', '周期性中等规模进攻'],
        ['15:00-25:00', '进攻推进', '摧毁敌方外围基地', '触发报复性进攻 + 定期波次'],
        ['25:00-30:00', '决战Boss', '击杀核心领地Boss', '疯狂防御，所有剩余部队出击'],
        ['30:00-35:00', '建造传送洞', '防守建造中的传送洞', '最后一波总攻（敌人全图集结）'],
        ['35:00+', '通关', '跳入传送洞，加载下一地图', '——'],
    ],
    col_widths=[2.5, 2.5, 5, 6]
)

doc.add_page_break()

# ============================================================
# 九、联机系统设计
# ============================================================
add_styled_heading('九、联机系统设计', level=1, color=RGBColor(0x1A, 0x47, 0x8A))

add_styled_heading('9.1 联机模式', level=2)
add_bullet('合作PvE：2-4名玩家共同对抗AI敌人')
add_bullet('主机托管（P2P）：一位玩家作为主机，其他人加入（减少服务器成本）')
add_bullet('后期可选：专用服务器支持（Dedicated Server），适合固定队伍长期游玩')

add_styled_heading('9.2 联机设计原则（防爆表）', level=2)
add_para('为控制开发量，联机功能遵循以下原则：', bold=True)
add_bullet('主机权威（Host Authority）：主机承担所有游戏逻辑计算，客户端仅做表现和输入')
add_bullet('使用Godot内置的高层网络API（@rpc + MultiplayerSpawner），避免底层网络编程')
add_bullet('仅同步关键状态：建筑位置/状态、单位位置/状态、资源数量、敌人位置/血量')
add_bullet('建筑交互（建造/升级）通过RPC调用，由主机验证后广播结果')
add_bullet('战斗使用客户端预测 + 主机校验，减少延迟感知')
add_bullet('第一版不实现匹配系统，仅支持好友直连（IP / Steam好友邀请）')
add_bullet('后续版本考虑接入Steamworks或Epic Online Services')

add_styled_heading('9.3 联机平衡调整', level=2)
add_table_with_style(
    ['项目', '单人', '2人联机', '3人联机', '4人联机'],
    [
        ['敌人生命值', '100%', '160%', '210%', '250%'],
        ['敌人数量', '100%', '140%', '170%', '200%'],
        ['资源消耗（传送洞）', '100%', '180%', '240%', '300%'],
        ['敌方进攻频率', '100%', '120%', '140%', '160%'],
        ['Boss生命值', '100%', '170%', '230%', '280%'],
    ],
    col_widths=[3, 3, 3, 3, 4]
)

doc.add_page_break()

# ============================================================
# 十、技术方案
# ============================================================
add_styled_heading('十、技术方案', level=1, color=RGBColor(0x1A, 0x47, 0x8A))

add_styled_heading('10.1 引擎选择', level=2)
add_para('选用 Godot Engine 4.x，核心理由：')
add_bullet('开源免费，无授权费用，适合独立开发者')
add_bullet('内置强大的网络模块（ENet、MultiplayerSpawner、@rpc）')
add_bullet('GDScript/C# 双语言支持，开发效率高')
add_bullet('地形系统使用 Godot 插件 Voxel Tools 实现，提供成熟的体素地形编辑、LOD和渲染能力')
add_bullet('完善的3D物理和导航系统（NavigationAgent3D）')
add_bullet('轻量级，启动快，构建体积小')

add_styled_heading('10.2 Voxel Tools 地形方案', level=2)
add_para('使用 Godot 生态中最成熟的体素插件 Voxel Tools（原 Zylann Voxel），而非手动基于 GridMap 搭建：')
add_bullet('Voxel Tools 提供开箱即用的体素地形生成、编辑、LOD、碰撞和流式加载')
add_bullet('支持平滑体素（Smooth Voxel）和方块体素（Blocky Voxel）两种模式，本项目采用平滑体素以获得类似英灵神殿的地形观感')
add_bullet('内置地形雕刻工具链（升高/降低/平滑/绘制纹理），可直接用于地图编辑器开发')
add_bullet('自动 LOD 和区块管理，减少手动性能优化工作')
add_bullet('体素数据可序列化为文件，满足"编辑器导出→运行时加载"的架构需求')
add_bullet('Voxel Tools 为 MIT 开源协议，无授权顾虑')

add_styled_heading('10.3 地图编辑器技术方案', level=2)
add_bullet('方案A（推荐）：基于 Voxel Tools 内置的地形编辑能力，开发一个独立的编辑场景，在Godot内完成所有地形雕刻和实体配置')
add_bullet('方案B：开发Godot编辑器插件，在编辑器视口中直接编辑地图')
add_bullet('地形数据由 Voxel Tools 自身的序列化机制保存，实体数据（建筑位置、资源点、敌人配置）以 JSON 文件存储')
add_bullet('运行时加载：先加载 Voxel Tools 地形数据，再读取 JSON 实体配置文件放置建筑和单位')

add_styled_heading('10.4 项目目录结构', level=2)
add_para('推荐的项目目录组织：', size=Pt(10))
code_text = """📁 project_root/
├── 📁 assets/              # 美术资源
│   ├── 📁 models/          # 3D模型（.glb/.gltf）
│   ├── 📁 textures/        # 贴图
│   ├── 📁 materials/       # 材质
│   ├── 📁 animations/      # 动画
│   └── 📁 audio/           # 音频
├── 📁 scenes/              # 场景文件
│   ├── 📁 maps/            # 地图场景
│   ├── 📁 buildings/       # 建筑场景
│   ├── 📁 units/           # 单位场景
│   ├── 📁 ui/              # UI场景
│   └── 📁 gameplay/        # 游戏玩法场景
├── 📁 scripts/             # 脚本代码
│   ├── 📁 core/            # 核心系统
│   ├── 📁 building/        # 建造系统
│   ├── 📁 combat/          # 战斗系统
│   ├── 📁 enemy/           # 敌人AI
│   ├── 📁 resource/        # 资源系统
│   ├── 📁 network/         # 网络系统
│   └── 📁 ui/              # UI脚本
├── 📁 shaders/             # 着色器
├── 📁 config/              # 配置文件
└── 📁 tests/               # 测试"""
add_para(code_text, size=Pt(9))

doc.add_page_break()

# ============================================================
# 十一、美术与音频
# ============================================================
add_styled_heading('十一、美术与音频', level=1, color=RGBColor(0x1A, 0x47, 0x8A))

add_styled_heading('11.1 美术风格', level=2)
add_para('游戏的美术风格应与 Voxel Tools 所呈现的世界观自然匹配，不预设过于死板的风格框定。整体方向参考《英灵神殿》的视觉语言：')
add_bullet('地形由 Voxel Tools 平滑体素生成，带有自然的起伏、纹理混合和植被覆盖，呈现类似英灵神殿的北欧风情')
add_bullet('模型风格：采用与体素地形协调的风格化低多边形（Stylized Low-Poly），避免写实高清模型在体素世界中产生违和感')
add_bullet('色彩方案：整体偏冷色调，光照柔和，营造神秘而富有探索感的氛围。不同地图主题各有主色调变化')
add_bullet('角色设计：造型简洁有辨识度，比例略偏写实（类似英灵神殿人物比例），而非Q版或方块人')
add_bullet('建筑外观：功能性外观设计，每种建筑类型在轮廓和配色上有清晰区分，与体素地形自然融合')
add_bullet('UI风格：简洁扁平，北欧风格装饰元素，低饱和度配色，避免炫目干扰')

add_styled_heading('11.2 美术资源规格', level=2)
add_para('以下为弹性参考规格，不强制严格遵守。资源制作时以"与 Voxel Tools 地形协调统一"为首要原则：')
add_table_with_style(
    ['资源类型', '格式', '参考面数', '参考贴图', '备注'],
    [
        ['角色模型', '.glb/.gltf', '2k-5k 三角面', '512 或 1K', '含基础动画，与英灵神殿角色精度接近'],
        ['建筑模型', '.glb/.gltf', '1k-3k 三角面', '256 或 512', '网格对齐建造，轮廓清晰可辨'],
        ['地形纹理', 'Voxel Tools 纹理数组', '——', '128 或 256', '多纹理混合（草地/泥土/岩石）'],
        ['UI元素', '.png / .svg', '——', '视情况', '扁平化北欧风格，矢量为主'],
        ['特效', 'Godot 粒子系统', '——', '——', '引擎内置，无需外部资源'],
    ],
    col_widths=[2.5, 3, 3, 3, 4.5]
)

add_styled_heading('11.3 音频设计', level=2)
add_bullet('背景音乐：每张地图1-2首氛围BGM，战斗时切换激昂变奏')
add_bullet('音效类别：采集音效、建造音效、战斗音效、UI音效、环境音效')
add_bullet('敌方进攻警报音效：波次来临前的预警音')
add_bullet('音频资源来源：免版税音效库 + 自行制作（简易音效可用BFXR等工具生成）')

doc.add_page_break()

# ============================================================
# 十二、开发规划
# ============================================================
add_styled_heading('十二、开发规划', level=1, color=RGBColor(0x1A, 0x47, 0x8A))

add_styled_heading('12.1 开发原则', level=2)
add_bullet('MVP优先：先做出可玩的最小核心循环，再逐步丰富内容')
add_bullet('垂直切片：优先完成一张地图的完整体验，再扩展到多地图')
add_bullet('单人开发友好：每个功能评估"能否在1-2周内完成"，超出的拆解或砍掉')
add_bullet('联机紧跟核心：单机核心循环跑通后立即加入联机，避免后期重构')
add_bullet('善用Asset Store：美术资源和音效优先使用现有资产，减少自制成本')

add_styled_heading('12.2 里程碑规划', level=2)
add_table_with_style(
    ['阶段', '时间（预估）', '目标', '核心交付物'],
    [
        ['M0: 原型验证', '第1-2周', '验证核心循环可行性', '可移动角色 + 体素地形 + 采集建造 + AI单位基础行为'],
        ['M1: 核心循环', '第3-5周', '完成单地图可玩版本', '完整建造系统 + 敌人AI + 战斗 + AI指令 + 传送洞通关'],
        ['M2: 内容填充', '第6-8周', '多地图 + 内容丰富', '3张地图 + 科技树 + Boss战 + UI完善'],
        ['M3: 打磨与联机', '第9-10周', '联机实现 + 体验打磨', 'P2P联机 + 平衡调整 + 性能优化 + Bug修复'],
        ['M4: 发布准备', '第11-12周', '发布上线', 'Steam页面 + 宣传物料 + 测试稳定 + Early Access发布'],
    ],
    col_widths=[3, 3, 4.5, 5.5]
)

add_styled_heading('12.3 技术风险与应对', level=2)
add_table_with_style(
    ['风险', '等级', '应对措施'],
    [
        ['体素世界性能优化', '中', '使用MultiMeshInstance3D + LOD + 区块加载'],
        ['敌人AI复杂度', '中', '使用分层状态机 + 有限行为树，优先简单可用的方案'],
        ['联机同步问题', '高', '主机权威架构 + 充分的内测 + 参考Godot官方联机Demo'],
        ['地图编辑器开发量', '中', '最小可用版本优先：能放方块、保存、加载即可'],
        ['单人开发精力不足', '高', '严格范围控制 + 善用Asset Store + 接受不完美'],
    ],
    col_widths=[4, 2, 10]
)

add_styled_heading('12.4 各阶段详细任务', level=2)

add_para('M0: 原型验证（第1-2周）', bold=True)
add_bullet('搭建Godot项目基础框架，配置目录结构')
add_bullet('实现第三人称角色控制器（移动、跳跃、视角）')
add_bullet('实现基础体素地形渲染（Voxel Tools 快速搭建 + 简单平面地形）')
add_bullet('实现基础采集交互（对准树木/石头 → 采集 → 资源UI显示）')
add_bullet('实现基础建造（选择建筑 → 网格放置 → 消耗资源 → 建筑生成）')
add_bullet('实现1种友方AI单位的行为逻辑（巡逻、遇敌战斗）')
add_bullet('验证：能否在5分钟内跑通"采集→建造→生产AI单位→指挥→战斗"循环')

add_para('M1: 核心循环（第3-5周）', bold=True)
add_bullet('完善建造系统：全部建筑类型、升级机制、拆除修理')
add_bullet('实现资源建筑自动产出')
add_bullet('实现AI指挥系统：跟随/驻守/进攻/撤回 四种指令，指令轮盘UI')
add_bullet('实现敌方基地系统：建筑群生成、单位巡逻、AI行为树')
add_bullet('实现战斗系统：近战/远程攻击、体力系统、伤害计算')
add_bullet('实现波次进攻系统：计时器、波次配置、进攻路径')
add_bullet('实现传送洞建造流程：建造点检测、资源消耗、建造进度、防守阶段')
add_bullet('开发并完成第一张地图"翠绿草原"')
add_bullet('验证：能否完整通关一张地图')

add_para('M2: 内容填充（第6-8周）', bold=True)
add_bullet('开发地图编辑场景（基于 Voxel Tools：地形雕刻 + 实体标记 + 保存加载）')
add_bullet('制作3张主题地图（草原、矿坑、沼泽）')
add_bullet('实现科技树全层级（Tier 0-4）')
add_bullet('添加5-6种敌人类型和每图1个Boss')
add_bullet('实现玩家装备系统（铁匠铺制造 + 装备栏）')
add_bullet('完善UI/UX：主菜单、HUD、建造菜单、小地图、指令轮盘')

add_para('M3: 打磨与联机（第9-10周）', bold=True)
add_bullet('搭建联机框架（ENet + RPC + MultiplayerSpawner）')
add_bullet('实现主机权威同步架构')
add_bullet('完成联机关键状态同步（建筑、单位、资源、敌人）')
add_bullet('联机平衡数值调整')
add_bullet('性能分析与优化（Draw Call、物理计算、AI性能）')
add_bullet('游戏平衡调整（资源产出、战斗难度、建筑数值）')
add_bullet('Bug修复和稳定性测试')
add_bullet('音频集成（BGM + 核心音效）')

add_para('M4: 发布准备（第11-12周）', bold=True)
add_bullet('视觉特效增强（粒子效果、后处理）')
add_bullet('最终平衡性调整和Bug修复')
add_bullet('Steam商店页面制作')
add_bullet('宣传视频和截图')
add_bullet('Early Access发布')
add_bullet('发布后修复预案准备')

doc.add_page_break()

# ============================================================
# 十三、附录
# ============================================================
add_styled_heading('十三、附录', level=1, color=RGBColor(0x1A, 0x47, 0x8A))

add_styled_heading('13.1 原始策划案', level=2)
add_para('以下为原始策划思路记录：', bold=False, italic=True)
add_para('1. 在类似英灵神殿的体素世界中，地图规模适中（穿越约2-4分钟），第三人称视角，可像英灵神殿般建造基地但简化（不考虑房屋承重），像魔兽争霸般建造生产建筑。', italic=True)
add_para('2. 玩家在地图中收集材料、建造建筑、击败敌人，最终在地上建造传送洞，跳入进入下一地图。', italic=True)
add_para('3. 敌人以基地建筑群模式出现，周期性进攻玩家。', italic=True)
add_para('4. 设计考量：传送洞建造点约束在敌方地盘内；尽量减少单人开发难度；地图采用手工制作+编辑器导出；规划联机功能但控制开发量。', italic=True)

add_styled_heading('13.2 后续扩展方向（远期规划）', level=2)
add_bullet('英雄单位系统：玩家可操控英雄角色，拥有独特技能和等级成长')
add_bullet('兵种克制系统：近战→远程→骑兵→近战的三角克制关系')
add_bullet('昼夜循环 + 天气系统：夜晚视野受限、雨天影响移动速度')
add_bullet('随机事件：地图中触发随机事件（商人、宝箱怪、陨石坠落资源）')
add_bullet('Mod支持：开放地图编辑器给玩家社区，支持创意工坊')
add_bullet('PVP模式：两队玩家在不同地图对抗，比拼通关速度或直接对战')

add_styled_heading('13.3 参考资源', level=2)
add_bullet('Godot Engine 官方文档：https://docs.godotengine.org/')
add_bullet('Godot 多人网络教程：https://docs.godotengine.org/en/stable/tutorials/networking/')
add_bullet('Voxel Tools 插件：https://github.com/Zylann/godot_voxel')
add_bullet('开源体素游戏参考：Veloren、Minetest、OpenGOAL')
add_bullet('免版税3D资产：Kenney.nl、Quaternius、Poly Pizza')
add_bullet('免版税音效：Freesound.org、Pixabay Sound Effects')

doc.add_paragraph()
doc.add_paragraph()

# 结尾
end_p = doc.add_paragraph()
end_p.alignment = WD_ALIGN_PARAGRAPH.CENTER
run = end_p.add_run('—— 文档完 ——')
run.font.size = Pt(11)
run.font.name = '微软雅黑'
run._element.rPr.rFonts.set(qn('w:eastAsia'), '微软雅黑')
run.font.color.rgb = RGBColor(0x99, 0x99, 0x99)
run.italic = True

# ============================================================
# 保存文档
# ============================================================
output_path = r'C:\Godot\Project\HoleWander\洞行者_游戏策划案.docx'
doc.save(output_path)
print(f'文档已保存至: {output_path}')
