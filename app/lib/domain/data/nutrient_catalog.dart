/// 营养成分标准目录（GB 28050 常见及扩展可标示营养素，纯 Dart 无 IO 依赖）
library;

/// 单个扩展营养素定义
class ExtraNutrientDef {
  const ExtraNutrientDef({
    required this.code,
    required this.nameZh,
    required this.unit,
    required this.aliases,
    this.nrvValue,
    this.blockedLeft = const [],
    this.category = '矿物质与维生素',
  });

  final String code;
  final String nameZh;
  final String unit;
  final List<String> aliases;
  final double? nrvValue;
  final List<String> blockedLeft;
  final String category;
}

/// 核心 9 项之外的扩展营养成分目录（按展示优先级排序）
const List<ExtraNutrientDef> kExtraNutrientCatalog = [
  ExtraNutrientDef(
    code: 'CHOLESTEROL',
    nameZh: '胆固醇',
    unit: 'mg',
    nrvValue: 300.0,
    aliases: ['胆固醇'],
    category: '脂类与其它',
  ),
  ExtraNutrientDef(
    code: 'CALCIUM',
    nameZh: '钙',
    unit: 'mg',
    nrvValue: 800.0,
    aliases: ['钙质', '钙'],
    blockedLeft: ['碳酸', '乳酸', '柠檬酸', '磷酸', '磷酸氢', '丙酸', '山梨酸', '氯化', '硫酸', '硬脂酸', '硅酸', '葡萄糖酸', '海藻酸', '氢氧化'],
    category: '矿物质',
  ),
  ExtraNutrientDef(
    code: 'IRON',
    nameZh: '铁',
    unit: 'mg',
    nrvValue: 15.0,
    aliases: ['铁质', '铁'],
    blockedLeft: ['焦磷酸', '乙二胺四乙酸', '硫酸亚', '富马酸亚', '还原', '氧化'],
    category: '矿物质',
  ),
  ExtraNutrientDef(
    code: 'ZINC',
    nameZh: '锌',
    unit: 'mg',
    nrvValue: 15.0,
    aliases: ['锌'],
    blockedLeft: ['葡萄糖酸', '硫酸', '氧化', '乳酸', '柠檬酸', '甘氨酸'],
    category: '矿物质',
  ),
  ExtraNutrientDef(
    code: 'POTASSIUM',
    nameZh: '钾',
    unit: 'mg',
    nrvValue: 2000.0,
    aliases: ['钾'],
    blockedLeft: ['山梨酸', '苯甲酸', '焦亚硫酸', '亚铁氰化', '柠檬酸', '碳酸', '碳酸氢', '磷酸', '氯化', '碘化', '硫酸', '安赛蜜'],
    category: '矿物质',
  ),
  ExtraNutrientDef(
    code: 'MAGNESIUM',
    nameZh: '镁',
    unit: 'mg',
    nrvValue: 300.0,
    aliases: ['镁'],
    blockedLeft: ['氯化', '硫酸', '碳酸', '硬脂酸', '硅酸', '氧化', '乳酸'],
    category: '矿物质',
  ),
  ExtraNutrientDef(
    code: 'PHOSPHORUS',
    nameZh: '磷',
    unit: 'mg',
    nrvValue: 700.0,
    aliases: ['磷'],
    blockedLeft: ['三聚', '焦', '六偏', '羟丙基二淀粉', '乙酰化二淀粉', '酸式', '卵', '大豆'],
    category: '矿物质',
  ),
  ExtraNutrientDef(
    code: 'IODINE',
    nameZh: '碘',
    unit: 'µg',
    nrvValue: 150.0,
    aliases: ['碘'],
    blockedLeft: ['海藻', '加', '无'],
    category: '矿物质',
  ),
  ExtraNutrientDef(
    code: 'SELENIUM',
    nameZh: '硒',
    unit: 'µg',
    nrvValue: 50.0,
    aliases: ['硒'],
    blockedLeft: ['富', '亚'],
    category: '矿物质',
  ),
  ExtraNutrientDef(
    code: 'VIT_A',
    nameZh: '维生素A',
    unit: 'µgRE',
    nrvValue: 800.0,
    aliases: ['维生素A', '维生素a', '维A', '视黄醇'],
    category: '维生素',
  ),
  ExtraNutrientDef(
    code: 'VIT_D',
    nameZh: '维生素D',
    unit: 'µg',
    nrvValue: 10.0,
    aliases: ['维生素D3', '维生素D', '维生素d', '维D'],
    category: '维生素',
  ),
  ExtraNutrientDef(
    code: 'VIT_E',
    nameZh: '维生素E',
    unit: 'mgα-TE',
    nrvValue: 14.0,
    aliases: ['维生素E', '维生素e', '维E'],
    category: '维生素',
  ),
  ExtraNutrientDef(
    code: 'VIT_C',
    nameZh: '维生素C',
    unit: 'mg',
    nrvValue: 100.0,
    aliases: ['维生素C', '维生素c', '维C', '抗坏血酸'],
    category: '维生素',
  ),
  ExtraNutrientDef(
    code: 'VIT_B1',
    nameZh: '维生素B1',
    unit: 'mg',
    nrvValue: 1.4,
    aliases: ['维生素B1', '维生素b1', '维B1', '硫胺素'],
    category: '维生素',
  ),
  ExtraNutrientDef(
    code: 'VIT_B2',
    nameZh: '维生素B2',
    unit: 'mg',
    nrvValue: 1.4,
    aliases: ['维生素B2', '维生素b2', '维B2', '核黄素'],
    category: '维生素',
  ),
  ExtraNutrientDef(
    code: 'VIT_B6',
    nameZh: '维生素B6',
    unit: 'mg',
    nrvValue: 1.4,
    aliases: ['维生素B6', '维生素b6', '维B6', '吡哆醇'],
    category: '维生素',
  ),
  ExtraNutrientDef(
    code: 'VIT_B12',
    nameZh: '维生素B12',
    unit: 'µg',
    nrvValue: 2.4,
    aliases: ['维生素B12', '维生素b12', '维B12', '钴胺素'],
    category: '维生素',
  ),
  ExtraNutrientDef(
    code: 'NIACIN',
    nameZh: '烟酸',
    unit: 'mg',
    nrvValue: 14.0,
    aliases: ['烟酸', '烟酰胺', '维生素B3', '维生素PP'],
    category: '维生素',
  ),
  ExtraNutrientDef(
    code: 'FOLATE',
    nameZh: '叶酸',
    unit: 'µgDFE',
    nrvValue: 400.0,
    aliases: ['叶酸', '维生素B9'],
    category: '维生素',
  ),
  ExtraNutrientDef(
    code: 'PANTOTHENIC',
    nameZh: '泛酸',
    unit: 'mg',
    nrvValue: 5.0,
    aliases: ['泛酸', '维生素B5'],
    category: '维生素',
  ),
  ExtraNutrientDef(
    code: 'BIOTIN',
    nameZh: '生物素',
    unit: 'µg',
    nrvValue: 30.0,
    aliases: ['生物素', '维生素H', '维生素B7'],
    category: '维生素',
  ),
  ExtraNutrientDef(
    code: 'TAURINE',
    nameZh: '牛磺酸',
    unit: 'mg',
    nrvValue: null,
    aliases: ['牛磺酸'],
    category: '功能成分',
  ),
  ExtraNutrientDef(
    code: 'INOSITOL',
    nameZh: '肌醇',
    unit: 'mg',
    nrvValue: null,
    aliases: ['肌醇'],
    category: '功能成分',
  ),
  ExtraNutrientDef(
    code: 'LACTOSE',
    nameZh: '乳糖',
    unit: 'g',
    nrvValue: null,
    aliases: ['乳糖'],
    category: '脂类与其它',
  ),
  ExtraNutrientDef(
    code: 'MONOUNSAT_FAT',
    nameZh: '单不饱和脂肪',
    unit: 'g',
    nrvValue: null,
    aliases: ['单不饱和脂肪酸', '单不饱和脂肪'],
    category: '脂类与其它',
  ),
  ExtraNutrientDef(
    code: 'POLYUNSAT_FAT',
    nameZh: '多不饱和脂肪',
    unit: 'g',
    nrvValue: null,
    aliases: ['多不饱和脂肪酸', '多不饱和脂肪'],
    category: '脂类与其它',
  ),
  ExtraNutrientDef(
    code: 'DHA',
    nameZh: 'DHA',
    unit: 'mg',
    nrvValue: null,
    aliases: ['二十二碳六烯酸', 'DHA'],
    category: '功能成分',
  ),
  ExtraNutrientDef(
    code: 'PREBIOTIC_FOS',
    nameZh: '低聚果糖',
    unit: 'g',
    nrvValue: null,
    aliases: ['低聚果糖', '益生元'],
    category: '功能成分',
  ),
  ExtraNutrientDef(
    code: 'CAFFEINE',
    nameZh: '咖啡因',
    unit: 'mg',
    nrvValue: null,
    aliases: ['咖啡因'],
    category: '功能成分',
  ),
];

final Map<String, ExtraNutrientDef> kExtraNutrientByCode = {
  for (final d in kExtraNutrientCatalog) d.code: d,
};

ExtraNutrientDef? findExtraNutrient(String code) => kExtraNutrientByCode[code];
