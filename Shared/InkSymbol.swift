import Foundation

/// 图标由名称推断，手动课与教务课使用同一套规则，无需改动存档。
enum InkSymbol: String, CaseIterable, Sendable {
    case design, laboratory, math, language, computing, physics, sport, music
    case literature, economics, engineering, medicine, art, law, history, course
    case biology, geography, psychology, architecture
    case exam, task, milestone, love, birthday, countdown, enrollment, graduation
    case classroom, moved, done, free

    /// 先识别跨学科的特殊课型。例如「大学物理实验」优先显示烧瓶，
    /// 「程序设计」优先显示代码。英文按单词匹配，避免 art 命中 smart。
    private static let subjects: [(symbol: InkSymbol, names: [String], words: Set<String>)] = [
        (.laboratory, ["实验", "化学", "化工", "分析化验"],
         ["lab", "labs", "laboratory", "chemistry", "biochemistry"]),
        (.computing, ["计算机", "程序设计", "编程", "软件", "算法", "数据结构", "数据库", "大数据",
                      "人工智能", "机器学习", "深度学习", "操作系统", "网络安全", "信息安全", "前端开发",
                      "面向对象", "数字电路", "单片机", "c语言", "c++", "c#", "python", "java"],
         ["computing", "computer", "programming", "informatics", "software", "algorithms", "database", "coding", "swift", "ai"]),
        (.architecture, ["建筑", "城市规划", "城乡规划", "园林", "室内设计"],
         ["architecture", "architectural", "urbanism"]),
        (.engineering, ["机械", "工程", "电工", "电子", "通信", "自动化", "制图", "材料", "电路", "机器人", "金工"],
         ["engineering", "mechanical", "electronics", "robotics"]),
        (.design, ["设计", "视觉传达", "排版", "交互", "构成基础", "插画"],
         ["design", "illustration", "typography"]),
        (.math, ["数学", "高数", "微积分", "代数", "概率", "统计", "几何", "数论", "离散", "运筹学", "线性规划"],
         ["math", "maths", "mathematics", "calculus", "statistics", "algebra", "geometry", "probability"]),
        (.physics, ["物理", "力学", "量子", "热学", "电磁", "光学", "天文"],
         ["physics", "mechanics", "thermodynamics", "astronomy", "optics"]),
        (.sport, ["体育", "体能", "健身", "健美", "田径", "游泳", "篮球", "足球", "排球", "网球",
                  "羽毛球", "乒乓球", "武术", "太极拳", "瑜伽", "运动训练"],
         ["pe", "sports", "sport", "athletics", "fitness", "swimming", "tennis", "yoga"]),
        (.music, ["音乐", "钢琴", "乐理", "器乐", "声乐", "合唱", "吉他", "视唱", "舞蹈", "作曲"],
         ["music", "piano", "singing", "dance", "composition"]),
        (.art, ["艺术", "美术", "绘画", "素描", "色彩", "摄影", "动画", "书法", "雕塑", "戏剧", "影视", "美学"],
         ["art", "arts", "painting", "photography", "drawing", "film", "sculpture"]),
        (.law, ["法学", "法律", "民法", "宪法", "刑法", "法治", "诉讼法", "国际法", "经济法", "商法"],
         ["law", "legal", "jurisprudence"]),
        (.psychology, ["心理", "认知科学", "精神分析"], ["psychology", "cognition"]),
        (.medicine, ["医学", "临床", "护理", "解剖", "药理", "药学", "生理学", "病理", "公共卫生", "急救", "口腔"],
         ["medicine", "medical", "nursing", "pharmacy", "anatomy", "physiology"]),
        (.biology, ["生物", "植物", "动物", "生态", "细胞", "遗传", "基因", "生命科学"],
         ["biology", "botany", "zoology", "ecology", "genetics"]),
        (.geography, ["地理", "地质", "测绘", "地球", "环境", "气象", "海洋", "遥感", "气候"],
         ["geography", "geology", "climate", "meteorology", "oceanography"]),
        (.economics, ["经济", "金融", "财务", "财政", "会计", "管理", "市场营销", "国际贸易", "商务", "审计", "投资"],
         ["economics", "economy", "finance", "accounting", "marketing", "business", "management"]),
        (.history, ["历史", "近现代史", "古代史", "世界史", "通史", "中国史", "党史", "考古", "文明史"],
         ["history", "historical", "archaeology"]),
        (.literature, ["文学", "语文", "写作", "古诗", "阅读与鉴赏", "国学", "诗词", "经典导读", "文献"],
         ["literature", "literary", "poetry", "writing"]),
        (.language, ["英语", "外语", "日语", "俄语", "法语", "德语", "韩语", "汉语", "西班牙语", "葡萄牙语",
                     "翻译", "口语", "听力", "听说", "语言学", "雅思", "托福"],
         ["english", "chinese", "japanese", "german", "french", "spanish", "linguistics", "translation", "ielts", "toefl"])
    ]

    static func course(_ title: String) -> Self {
        let folded = title.folding(options: .widthInsensitive, locale: nil).lowercased()
        let compact = folded.filter { !$0.isWhitespace }
        guard !compact.isEmpty else { return .course }
        let words = Set(folded.split { !$0.isASCII || !$0.isLetter }.map(String.init))
        for subject in subjects {
            if !subject.words.isDisjoint(with: words) || subject.names.contains(where: { compact.contains($0) }) {
                return subject.symbol
            }
        }
        return .course
    }

    static func milestone(_ item: Milestone) -> Self {
        switch item.category {
        case .birthday: .birthday
        case .exam: .exam
        case .relationship: .love
        case .enrollment: .enrollment
        case .graduation: .graduation
        case .personal, .custom: item.direction == .countdown ? .countdown : .milestone
        }
    }
}
