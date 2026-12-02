import Foundation
import Combine
import os

#if DEBUG
/// 难度配方日志：`log show --predicate 'subsystem == "com.glimmerwood.app"'` 可直接看曲线。
private let difficultyLog = Logger(subsystem: "com.glimmerwood.app", category: "difficulty")
#endif

/// 题库加载与关卡组织（M21：关卡数由剪影复杂度决定，不再固定 1000）。
/// 20 个地标按剪影部件多寡分档：单线单体少、多层多部件多，总关卡数自然落在
/// 950（5×32 + 10×46 + 5×66，非刻意凑整）。关卡 id 连续 0..<totalLevels，
/// 星级仍按 puzzle.id（world-XXXX）存——重切关卡段不会错位已有存档。
/// 复用既有换关/解锁/星级架构；世界地图在其上叠加「区域→地标」叙事层级。
final class PuzzleBank: ObservableObject {
    static let shared = PuzzleBank()

    @Published private(set) var allPuzzles: [Puzzle] = []
    @Published private(set) var levels: [Level] = []
    /// 尾关尺寸升级的关卡 id（M35）：地图节点据此加角标、棋盘据此给一句交代。
    /// 用集合而非按位置现算——升级规则以后若调整，UI 不用跟着改。
    @Published private(set) var upgradeLevelIDs: Set<Int> = []
    /// 竞速关的关卡 id（M38）：每座地标固定插 1 关，限时解开、超时不失败只影响星级。
    /// 地图节点据此加计时角标、棋盘给倒计时、结算给成绩口径。用集合存，规则以后调整 UI 不用跟着改。
    @Published private(set) var timedLevelIDs: Set<Int> = []
    /// 题库资源缺失/解码失败。Release 下没有 assertionFailure 的崩溃，
    /// 但也不能让玩家看到一张进度 0/0、点哪都没反应的地图——由 ContentView 换成一页说明。
    @Published private(set) var loadFailed = false

    private let starKey = "firefly_world_stars"
    /// 难度排布版本：改 buildLevels 的铺排规则必须 +1，触发一次星级清空（见 loadStars）。
    /// v2（M35）：难度按逻辑求解器重标 + 6×6 补 L3 + 段内配方改为比例插值。
    /// v3（M38）：L2 段内深题提前制造早期 aha + 每地标 1 关竞速计时。题目顺序变了，旧星表必清。
    private let layoutVersionKey = "firefly_difficulty_layout"
    private let currentLayoutVersion = 3
    private var stars: [String: Int] = [:]

    private init() {
        loadPuzzles()
        buildLevels()
        loadStars()
    }

    private func loadPuzzles() {
        guard let url = Bundle.main.url(forResource: "world_bank", withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            assertionFailure("题库资源 world_bank.json 未找到")
            loadFailed = true
            return
        }
        do {
            allPuzzles = try JSONDecoder().decode([Puzzle].self, from: data)
        } catch {
            assertionFailure("题库解码失败: \(error)")
            loadFailed = true
        }
    }

    /// 全题铺排：每座地标内部按「低 → 中 → 高」爬坡，最后 2 关棋盘升一档（M35 尺寸阶梯）。
    ///
    /// M31 之前是「全题按 尺寸→难度 全局升序切段」，三段各自太长：
    /// 前 138 关全是 6×6/L1、138–419 全是 6×6/L2——4 个半地标里玩家感知不到任何变化；
    /// 而 7×7、8×8 的起始段又退回 L1，格子变大反而更简单，和「我变强了」正好相反。
    ///
    /// 现在的四步：
    /// 1. **尺寸按地标分配**：一座地标整段用同一种主棋盘，切换只发生在两座地标之间。
    ///    6×6 覆盖前 9 座（0–397）、7×7 覆盖 6 座（398–713）、8×8 覆盖 5 座（714–949）。
    /// 2. **段内配方按设计意图**：每座地标 L1 占比从段首到段尾递减、L3 递增（见 recipe）。
    /// 3. **尾关尺寸升级**：每座地标最后 2 关从更大尺寸的 L3 池取（6×6/7×7 → 8×8），
    ///    用「格子变大」这种一眼可见的信号标出每座地标的终点，取代抽象的星级尖峰。
    ///    8×8 已是最大尺寸，不升级。升级关的份额从本尺寸的 low→mid→high 依次扣回，
    ///    总关卡数仍严格等于 950。
    /// 4. **同档内按 depth 排序**：先浅后深，地标内部因此还有细爬坡。
    ///
    /// 每段的难度配方：一座地标从段首走到段尾，L1 占比递减、L3 占比递增。
    ///
    /// M35 之前是「低档题全用 + 中档题全用、余量才给高档」，等于让题库储量替设计做决定：
    /// 6×6 池 420 道刚好够铺 398 关，L3 配额恒为 0——前 9 座地标的末关永远拿不到硬题，
    /// 而新手恰恰是在这里决定要不要留下来。现在改成按设计意图给比例，储量不足时才回落。
    private struct Recipe {
        let lowStart: Double, lowEnd: Double     // 段首 / 段尾的 L1 占比
        let highStart: Double, highEnd: Double   // 段首 / 段尾的 L3 占比
    }

    private func recipe(for size: Int) -> Recipe {
        switch size {
        case 6:  return Recipe(lowStart: 0.42, lowEnd: 0.10, highStart: 0.00, highEnd: 0.28)
        case 7:  return Recipe(lowStart: 0.22, lowEnd: 0.05, highStart: 0.16, highEnd: 0.52)
        default: return Recipe(lowStart: 0.10, lowEnd: 0.00, highStart: 0.38, highEnd: 0.70)
        }
    }

    /// 尾关尺寸升级规则（M35）：每座地标最后几关换更大棋盘，8×8 已是上限。
    /// 2 关是权衡：1 关太短不易察觉，3 关以上会挤掉本尺寸的高档题。
    private let upgradeTailCount = 2
    private func upgradeSize(for size: Int) -> Int? {
        switch size {
        case 6, 7: return 8
        default:   return nil
        }
    }

    private func buildLevels() {
        guard !allPuzzles.isEmpty else { return }

        // 池：size → difficulty → 题目。桶内按 (depth, id) 排序——
        // 同一档里先给浅的、后给深的，铺排顺序取题时就自带细爬坡。
        var pools: [Int: [Int: [Puzzle]]] = [:]
        for p in allPuzzles { pools[p.size, default: [:]][p.difficulty, default: []].append(p) }
        for size in pools.keys {
            for diff in pools[size]!.keys {
                pools[size]![diff]!.sort { ($0.depth ?? 0, $0.id) < ($1.depth ?? 0, $1.id) }
            }
        }
        let sizes = pools.keys.sorted()
        guard let firstSize = sizes.first else { return }

        // 1) 地标 → 尺寸：装不下就升一档，不回头。切换点因此天然落在两座地标之间。
        var plan: [(landmark: Landmark, size: Int)] = []
        var usedBySize: [Int: Int] = [:]
        var sizeIndex = 0
        for lm in Landmark.all {
            while sizeIndex < sizes.count - 1,
                  (usedBySize[sizes[sizeIndex]] ?? 0) + lm.levelCount > capacity(of: sizes[sizeIndex], in: pools) {
                sizeIndex += 1
            }
            let size = sizes[sizeIndex]
            plan.append((lm, size))
            usedBySize[size, default: 0] += lm.levelCount
        }

        // 2) 连续同尺寸的地标归成一段
        var segments: [[(landmark: Landmark, size: Int)]] = []
        for item in plan {
            if segments.last?.first?.size == item.size {
                segments[segments.count - 1].append(item)
            } else {
                segments.append([item])
            }
        }

        // 3) 段内按配方取题；每座地标内低 → 中 → 高
        var cursor: [Int: [Int: Int]] = [:]
        var ordered: [Puzzle] = []
        var upgrades: Set<Int> = []
        var timed: Set<Int> = []

        /// 题目签名：把 solution 坐标排序后拼成字符串，用来识别「同一解的不同分区变体」。
        /// 题库由二面体变换派生（gen_world_bank.py），相邻 id 的题常常是同一解换了个分区，
        /// 铺排若把它们放进相邻关卡，玩家会看到两关萤火虫位置完全一样（M86：第 31/32 关）。
        func solutionKey(_ p: Puzzle) -> String {
            p.solution.map { "\($0[0]),\($0[1])" }.sorted().joined(separator: ";")
        }

        /// 取题时跳过与「上一题」同解的变体，cursor 继续往前走：
        /// 原本 world-1072/1073 相邻会被一起取走，现在 1073 被跳过、自然取到 1074。
        func takeUpTo(_ count: Int, size: Int, diff: Int, avoiding key: String? = nil) -> [Puzzle] {
            guard count > 0, let bucket = pools[size]?[diff] else { return [] }
            var i = cursor[size]?[diff] ?? 0
            var got: [Puzzle] = []
            var lastKey = key
            while got.count < count, i < bucket.count {
                let p = bucket[i]; i += 1
                let k = solutionKey(p)
                if k == lastKey { continue }   // 同解变体：跳过，不占关卡名额
                got.append(p); lastKey = k
            }
            cursor[size, default: [:]][diff] = i
            return got
        }

        for seg in segments {
            let size = seg[0].size
            let r = recipe(for: size)
            let count = seg.count

            for (index, item) in seg.enumerated() {
                let total = item.landmark.levelCount
                // 本关在地标内的起始全局 id（M38 竞速关定位用，追加顺序见下方）。
                let landmarkStart = ordered.count
                // 段内进度 0…1：第一座地标最松，最后一座最紧。
                let t = count <= 1 ? 0 : Double(index) / Double(count - 1)
                let lowPct = r.lowStart + (r.lowEnd - r.lowStart) * t
                let highPct = r.highStart + (r.highEnd - r.highStart) * t
                var wantLow = min(total, Int((Double(total) * lowPct).rounded()))
                var wantHigh = min(total - wantLow, Int((Double(total) * highPct).rounded()))
                var wantMid = total - wantLow - wantHigh

                // M35 尾关升级：扣出最后几关的份额，改从更大尺寸的 L3 池取。
                // 从最高档往下扣（升级关本质是"更难的 L3"），不够再退到中/低档。
                let upCount = upgradeSize(for: size) == nil ? 0 : min(upgradeTailCount, total)
                var upgrade = 0
                if upCount > 0 {
                    let fromHigh = min(upCount, wantHigh); wantHigh -= fromHigh; upgrade += fromHigh
                    let fromMid = min(upCount - upgrade, wantMid); wantMid -= fromMid; upgrade += fromMid
                    let fromLow = min(upCount - upgrade, wantLow); wantLow -= fromLow; upgrade += fromLow
                }

                // 取题顺序：低 → 高 → 中。中档池最厚，留到最后拿，够不够都不影响另两档。
                // 每档以上一档的末题为基准跳过同解变体，避免相邻关卡拿到同一解。
                var gotLow = takeUpTo(wantLow, size: size, diff: 1,
                                      avoiding: ordered.last.map(solutionKey))
                var gotHigh = takeUpTo(wantHigh, size: size, diff: 3,
                                       avoiding: gotLow.last.map(solutionKey))
                // 低 / 高储量不够时，把缺口交给中档（中档最容易借到）。
                let filledLow = gotLow.count
                let filledHigh = gotHigh.count
                let midCount = max(0, total - upgrade - filledLow - filledHigh)
                var gotMid = takeUpTo(midCount, size: size, diff: 2,
                                      avoiding: gotHigh.last.map(solutionKey) ?? gotLow.last.map(solutionKey))

                // 中档也不够（题库储量异常时的保险），再把缺口折回低 / 高。
                if gotMid.count < midCount {
                    let short = midCount - gotMid.count
                    gotLow += takeUpTo(short, size: size, diff: 1,
                                       avoiding: gotLow.last.map(solutionKey))
                    gotHigh += takeUpTo(short - (gotLow.count - filledLow), size: size, diff: 3,
                                        avoiding: gotHigh.last.map(solutionKey))
                }

                // M38 方案1：把中档里最深的一小撮提前，制造前段的「啊哈」时刻。
                // 中档池已按 depth 升序排好（浅→深），这里取最深 1/3 插到浅档之后，
                // 于是每座地标内部节奏变成「L1 热身 → 一道绕的 L2 → L2 缓爬 → L3 → 升级关」，
                // 而不是一路平铺到最后一关才见难度。数量、尺寸、存档 id 全不变。
                if gotMid.count >= 6 {
                    let split = gotMid.count * 2 / 3
                    let deep = Array(gotMid[split...])
                    let shallow = Array(gotMid[..<split])
                    // 深题均匀拆成 2–3 段插进浅档，避免堆在一起又成一个尖峰。
                    let chunks = min(3, deep.count)
                    var merged = shallow
                    let per = max(1, deep.count / chunks)
                    var pos = merged.count / (chunks + 1)
                    var offset = 0
                    while offset < deep.count {
                        let end = min(offset + per, deep.count)
                        pos = min(pos, merged.count)
                        merged.insert(contentsOf: deep[offset..<end], at: pos)
                        offset = end
                        pos = min(pos + merged.count / (chunks + 1), merged.count)
                    }
                    gotMid = merged
                }

                ordered += gotLow + gotMid + gotHigh

                // M38 竞速关：每座地标固定 1 关，落在 L1/L2 交界之后、L3 之前的中前段。
                // 避开首关（新手第一关不限时）和尾部升级关；关卡流里每隔一座地标错开，免得节拍太密。
                if item.landmark.id % 2 == 0, gotMid.count > 4 {
                    let timedLocal = landmarkStart + gotLow.count + max(1, gotMid.count / 3)
                    if timedLocal >= landmarkStart + 1, timedLocal < ordered.count - upgrade {
                        timed.insert(timedLocal)
                    }
                }

                // 升级关追加在最后：尺寸变大、难度最高，作为地标的收尾尖峰。
                // M86：以紧邻的上一关为基准跳过同解变体——第 31/32 关正是这里取到了
                // world-1072/1073（同解、只差 3 格分区），加基准后自然取到 1074。
                if upgrade > 0, let upSize = upgradeSize(for: size) {
                    let tail = takeUpTo(upgrade, size: upSize, diff: 3,
                                        avoiding: ordered.last.map(solutionKey))
                    let start = ordered.count
                    ordered += tail
                    for id in start..<ordered.count { upgrades.insert(id) }
                }
            }
        }
        upgradeLevelIDs = upgrades
        timedLevelIDs = timed

        // 关卡数必须与地标段严格对齐，否则 range 与关卡错位
        let need = Landmark.totalLevels
        if ordered.count > need {
            ordered = Array(ordered.prefix(need))
        } else if ordered.count < need {
            var spare: [Puzzle] = []
            for size in sizes {
                for d in 1...3 {
                    guard let bucket = pools[size]?[d] else { continue }
                    let i = cursor[size]?[d] ?? 0
                    if i < bucket.count { spare += bucket[i...] }
                }
            }
            ordered += spare.prefix(need - ordered.count)
        }

        // M86 兜底：取题避让已消掉绝大多数同解相邻，但「深题插队重排」和「跨地标边界」
        // 仍可能留下零星同解对。这里用同尺寸同难度、未被使用、与前后都不同解的题替换后者，
        // 优先挑 depth 最接近的，不破坏段内爬坡。总数与 id 唯一性不变。
        var usedIDs = Set(ordered.map(\.id))
        for i in 1..<ordered.count {
            let key = solutionKey(ordered[i])
            guard key == solutionKey(ordered[i - 1]) else { continue }
            let nextKey = i + 1 < ordered.count ? solutionKey(ordered[i + 1]) : nil
            let cur = ordered[i]
            guard let bucket = pools[cur.size]?[cur.difficulty] else { continue }
            var best: Puzzle?
            var bestDelta = Int.max
            for c in bucket where !usedIDs.contains(c.id) {
                let ck = solutionKey(c)
                guard ck != key, (nextKey == nil || ck != nextKey!) else { continue }
                let delta = abs((c.depth ?? 0) - (cur.depth ?? 0))
                if delta < bestDelta { best = c; bestDelta = delta }
            }
            if let rep = best {
                usedIDs.remove(cur.id)
                usedIDs.insert(rep.id)
                ordered[i] = rep
            }
        }

        levels = ordered.enumerated().map { Level(id: $0.offset, puzzle: $0.element, stars: 0) }

        #if DEBUG
        logDifficultyProfile(segments.map { ($0.first?.size ?? firstSize, $0.map(\.landmark.levelCount)) })
        #endif
    }

    /// 各尺寸的目标容纳关数：决定哪种棋盘覆盖哪几座地标。
    ///
    /// 不直接用题库总量——M35 补题后 6×6 池从 420 涨到 502，若继续按总量贪心，
    /// 第 10 座地标就会被拉进 6×6 段，整条难度曲线跟着漂。这里的数值是补题前
    /// 贪心得到的结果（6×6 覆盖地标 0–8 / 7×7 覆盖 9–14 / 8×8 覆盖 15–19），
    /// 改题库构成时不要动它。
    private let sizeTarget: [Int: Int] = [6: 420, 7: 340, 8: 240]

    private func capacity(of size: Int, in pools: [Int: [Int: [Puzzle]]]) -> Int {
        let actual = (pools[size] ?? [:]).values.reduce(0) { $0 + $1.count }
        return min(sizeTarget[size] ?? actual, actual)
    }

    #if DEBUG
    /// 启动时把每座地标的档位构成与深度区间打到 system log（Release 不编译）。
    /// 只打档位构成看不出「末关有没有更难」，所以要一并打 depth 范围。
    private func logDifficultyProfile(_ segments: [(size: Int, counts: [Int])]) {
        var levelID = 0
        for seg in segments {
            difficultyLog.log("段 size=\(seg.size, privacy: .public) 共 \(seg.counts.count) 座地标")
            for n in seg.counts {
                let upper = min(levelID + n, levels.count)
                guard levelID < upper else { continue }
                let slice = levels[levelID..<upper]
                let counts = (1...3).map { d in slice.filter { $0.puzzle.difficulty == d }.count }
                let depths = slice.map { $0.puzzle.depth ?? 0 }
                difficultyLog.log("  关 \(levelID)–\(upper - 1)：L1×\(counts[0]) L2×\(counts[1]) L3×\(counts[2])，深度 \(depths.min() ?? 0)–\(depths.max() ?? 0)")
                levelID = upper
            }
        }
    }
    #endif

    private func loadStars() {
        // 排布版本迁移：星级按 puzzle.id 存，难度重排后同一道题会挪到别的地标。
        // 若沿用旧星表，地图会出现「后面亮着、前面黑着」的断档，还会让 unlockedThrough 跳到很后面。
        // 开发期直接清一次，比留一份假进度诚实；上线后若再改排布，需要另做「按题目映射进度」的迁移。
        let savedLayout = UserDefaults.standard.integer(forKey: layoutVersionKey)
        if savedLayout != currentLayoutVersion {
            UserDefaults.standard.set([:], forKey: starKey)
            UserDefaults.standard.set(currentLayoutVersion, forKey: layoutVersionKey)
            stars = [:]
        } else {
            stars = UserDefaults.standard.dictionary(forKey: starKey) as? [String: Int] ?? [:]
        }
        refreshStars()
    }

    private func refreshStars() {
        levels = levels.map { lvl in
            Level(id: lvl.id, puzzle: lvl.puzzle, stars: stars[lvl.puzzle.id] ?? 0)
        }
    }

    /// 通关后记录星级（只升不降）。
    func recordStars(levelID: Int, stars earned: Int) {
        guard levels.indices.contains(levelID) else { return }
        let puz = levels[levelID].puzzle
        let best = max(stars[puz.id] ?? 0, earned)
        stars[puz.id] = best
        UserDefaults.standard.set(stars, forKey: starKey)
        levels[levelID] = Level(id: levelID, puzzle: puz, stars: best)
        objectWillChange.send()
    }

    func level(at index: Int) -> Level? {
        levels.indices.contains(index) ? levels[index] : nil
    }

    /// 清空全部进度（设置页「重置进度」）。
    /// 只清星级与解锁（星级即解锁依据），不动主题/音效/故乡名这些偏好——
    /// 玩家想重玩一遍，不是想把 App 恢复出厂。
    func resetProgress() {
        stars = [:]
        UserDefaults.standard.set([:], forKey: starKey)
        refreshStars()
        objectWillChange.send()
    }

    func nextUnfinishedLevel() -> Int? {
        levels.first { $0.stars == 0 }?.id
    }

    // MARK: - 线性解锁
    /// 已解锁到的最大关卡 id。第 0 关永远开放；通关第 N 关解锁第 N+1 关。
    /// 存量迁移：老玩家乱点过后面的关 → 取「已点亮最大关 + 1」，一把全打开，不锁回去。
    var unlockedThrough: Int {
        let maxCleared = levels.filter { $0.stars > 0 }.map(\.id).max() ?? -1
        return min(maxCleared + 1, max(levels.count - 1, 0))
    }

    func isUnlocked(_ id: Int) -> Bool { id <= unlockedThrough }

    /// 当前玩家"下一关"（全局进度的最前沿），用于世界地图定位。
    var currentLevelID: Int { unlockedThrough }

    // MARK: - 区域（4 个）
    /// 区域段 = 该区 5 个地标关卡段的并集（地标关卡数不等长，故累加而非等分）。
    func range(for region: ForestRegion) -> Range<Int> {
        let owned = Landmark.all.filter { $0.region == region }
        guard let first = owned.first, let last = owned.last else { return 0..<0 }
        return first.range.lowerBound..<min(last.range.upperBound, levels.count)
    }

    func isRegionComplete(_ region: ForestRegion) -> Bool {
        let r = range(for: region)
        return !r.isEmpty && r.allSatisfy { starsForLevel($0) > 0 }
    }

    func regionProgress(_ region: ForestRegion) -> (lit: Int, total: Int) {
        let r = range(for: region)
        return (r.filter { starsForLevel($0) > 0 }.count, r.count)
    }

    /// 区域是否已解锁：第一张永久开放；之后需上一张全亮，或本区域已有玩家进度（存量兼容）。
    func isRegionUnlocked(_ region: ForestRegion) -> Bool {
        guard region.rawValue > 0 else { return true }
        let previous = ForestRegion.allCases[region.rawValue - 1]
        if isRegionComplete(previous) { return true }
        let r = range(for: region)
        return r.contains { starsForLevel($0) > 0 }
    }

    // MARK: - 地标（20 个，每区 5 个）
    func landmarks(in region: ForestRegion) -> [Landmark] {
        Landmark.all.filter { $0.region == region }
    }

    func landmark(at id: Int) -> Landmark? {
        Landmark.all.indices.contains(id) ? Landmark.all[id] : nil
    }

    /// M32：关卡属于哪座地标。棋盘顶部要靠它显示「地标名 · 第 n 关」——
    /// 旧版只有「第 33 关」，跨地标后玩家看不出自己已经换了一片地方。
    func landmark(containing levelID: Int) -> Landmark? {
        Landmark.all.first { $0.range.contains(levelID) }
    }

    func range(for landmark: Landmark) -> Range<Int> {
        landmark.range
    }

    func landmarkProgress(_ landmark: Landmark) -> (lit: Int, total: Int) {
        let r = landmark.range
        return (r.filter { starsForLevel($0) > 0 }.count, r.count)
    }

    func isLandmarkComplete(_ landmark: Landmark) -> Bool {
        let r = landmark.range
        return !r.isEmpty && r.allSatisfy { starsForLevel($0) > 0 }
    }

    /// 地标是否已解锁：本地标首关是否已解锁。
    func isLandmarkUnlocked(_ landmark: Landmark) -> Bool {
        isUnlocked(landmark.range.lowerBound)
    }

    /// 玩家当前所在的地标（contains 当前关），世界地图据此定位。
    var currentLandmark: Landmark {
        Landmark.all.first { $0.range.contains(currentLevelID) } ?? Landmark.all[0]
    }

    var currentRegion: ForestRegion { currentLandmark.region }

    private func starsForLevel(_ id: Int) -> Int {
        levels.indices.contains(id) ? levels[id].stars : 0
    }

    // MARK: - 全局进度
    var totalLit: Int { levels.filter { $0.stars > 0 }.count }
    var globalProgress: Double {
        levels.isEmpty ? 0 : Double(totalLit) / Double(levels.count)
    }

    /// 每日题：按本地日期确定性取一题（同一天全设备一致）。
    func dailyPuzzle(for date: Date = Date()) -> (puzzle: Puzzle, seed: Int) {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd"
        let seed = fnv1a(fmt.string(from: date))
        var rng = SplitMix64(seed: seed)
        let pool = allPuzzles.filter { $0.size == 6 }
        let idx = Int(rng.next() % UInt64(max(pool.count, 1)))
        let p = pool.isEmpty ? (allPuzzles.first ?? placeholder) : pool[idx]
        return (p, seed)
    }

    private func fnv1a(_ s: String) -> Int {
        var h: UInt64 = 2166136261
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 16777619 }
        return Int(h & 0xFFFFFFFF)
    }

    private var placeholder: Puzzle {
        Puzzle(id: "placeholder", size: 6,
               regions: Array(repeating: Array(repeating: 0, count: 6), count: 6),
               solution: [], difficulty: 1, variant: "normal",
               techniquesUsed: [], solveSteps: [], depth: 0)
    }
}

/// 世界地图的四个区域。rawValue 对应关卡段：0→0..249, 1→250..499 ...
enum ForestRegion: Int, CaseIterable, Identifiable {
    case forest = 0       // 萤火密林
    case cradle = 1       // 文明火种
    case towns = 2        // 万家灯火
    case cosmos = 3       // 星海遗迹

    var id: Int { rawValue }

    var name: String {
        switch self {
        case .forest: return NSLocalizedString("萤火密林", comment: "")
        case .cradle: return NSLocalizedString("文明火种", comment: "")
        case .towns:   return NSLocalizedString("万家灯火", comment: "")
        case .cosmos:  return NSLocalizedString("星海遗迹", comment: "")
        }
    }

    var subtitle: String {
        switch self {
        case .forest: return NSLocalizedString("故事开始的地方", comment: "")
        case .cradle: return NSLocalizedString("古老的火光", comment: "")
        case .towns:  return NSLocalizedString("人间烟火", comment: "")
        case .cosmos: return NSLocalizedString("照亮更远的地方", comment: "")
        }
    }

    var symbol: String {
        switch self {
        case .forest: return "leaf.fill"
        case .cradle: return "triangle.fill"
        case .towns:  return "building.2.fill"
        case .cosmos: return "sparkles"
        }
    }

    /// 整张区域全亮后的揭幕旁白。
    /// M50：原来 4 条是裸中文字面量，Text(String) 走 verbatim → en/es/fr 下漏中文。
    /// 与 name/subtitle 一致改为数据层 NSLocalizedString，调用点 Text(String) 显示本地化结果。
    var revealLine: String {
        switch self {
        case .forest: return NSLocalizedString("林间重归灯火，萤火栖满枝头。", comment: "")
        case .cradle: return NSLocalizedString("沉睡的巨石睁开眼睛，古老的光醒了。", comment: "")
        case .towns:  return NSLocalizedString("万家灯火次第亮起，城市醒了。", comment: "")
        case .cosmos: return NSLocalizedString("最后一点微光也没入星海——世界亮了。", comment: "")
        }
    }
}

/// 剪影复杂度分档：部件越少、关卡越短；多层/多部件的塔与神殿更长。
/// 数值按 LandmarkSilhouette 里每幅 Path 的 fills/strokes/lamps 部件数估出，
/// 20 个地标关卡数之和 = 950（5×32 + 10×46 + 5×66，剪影怎么长地图就多长）。
private enum SilhouetteScale: Int {
    case slim = 32      // 单线/单体：溪谷、石径、木屋、灯塔
    case medium = 46    // 2-3 部件：湖畔、河岸、楼阁
    case layered = 66   // 多层/多部件：花园、神殿、五重塔

    var levelCount: Int { rawValue }
}

/// 地标：区域里的一个可点亮的美丽地点，关卡数由剪影复杂度决定。
struct Landmark: Identifiable, Equatable {
    let id: Int            // 0..19，全局连续
    let region: ForestRegion
    let slot: Int          // 区域内序号 0..4
    let name: String
    let symbol: String
    let intro: String
    let revealLine: String // 本地标全亮时的揭幕旁白
    let levelCount: Int

    /// 关卡段 = 前面所有地标关卡数之和起，长度 = 自己关卡数。
    /// 不用 id×常量，因为各地标长短不等。
    var range: Range<Int> {
        let start = Landmark.all.prefix(id).reduce(0) { $0 + $1.levelCount }
        return start..<(start + levelCount)
    }

    /// 全地图关卡总数（= 所有地标关卡数之和），世界进度分母的唯一来源。
    static var totalLevels: Int { all.reduce(0) { $0 + $1.levelCount } }

    static let all: [Landmark] = {
        // (名称, 图标, 一句引入, 全亮揭幕, 剪影复杂度)
        let catalog: [(ForestRegion, [(String, String, String, String, SilhouetteScale)])] = [
            (.forest, [
                ("萤火溪谷", "water.waves", "溪水还记得倒影。", "第一缕光落进溪谷，水面上有了星星。", .slim),
                ("苔痕石径", "leaf.fill", "石阶通向林子深处。", "苔痕发亮，小路不再藏于黑暗。", .slim),
                ("古树广场", "tree.fill", "老树在等谁归来。", "古树舒展枝桠，栖满了回家的萤火。", .medium),
                ("林间木屋", "house.fill", "有人留了一盏灯。", "木屋的窗亮了，像在说欢迎回来。", .slim),
                ("月照湖畔", "moon.fill", "湖面空了很久。", "月光落回湖心，萤火与它作伴。", .medium)
            ]),
            (.cradle, [
                ("尼罗河岸", "water.waves", "河水载着旧故事。", "河岸亮起，古老的名字随波浮现。", .slim),
                ("金字塔", "triangle.fill", "石头记得法老。", "光爬上塔尖，金字塔在夜里睁眼。", .medium),
                ("空中花园", "flower.fill", "传说中的绿意。", "层层花影重新舒展，空中有了光。" , .layered),
                ("长城烽火", "flame.fill", "烽火台沉默已久。", "一座座烽燧连成火线，长城醒了。", .layered),
                ("神殿石柱", "building.columns.fill", "众神的名字刻在石上。", "石柱间透出暖光，神殿不再冷清。", .layered)
            ]),
            (.towns, [
                ("罗马广场", "building.2.fill", "石砖上曾有喧闹。", "广场重新亮起，仿佛又听见人声。", .medium),
                ("卢浮宫", "building.columns", "艺术不再怕黑。", "长廊一盏盏亮起，画中人重新可见。", .medium),
                ("比萨斜塔", "building.fill", "斜了也不肯倒。", "塔身被光勾出轮廓，影子落在广场上。", .medium),
                ("京都古塔", "building.2.fill", "风铃在等夜灯。", "古塔亮起，风铃终于有了光可照。", .layered),
                ("布拉格钟楼", "clock.fill", "指针停了太久。", "钟面重新走动，整座城跟着呼吸。", .medium)
            ]),
            (.cosmos, [
                ("大灯塔", "building.fill", "为远航的人留光。", "灯塔转起，光扫过海面，船有了方向。", .slim),
                ("天空之城", "cloud.fill", "云上没有路。", "云层被点亮，一座城浮在光里。", .medium),
                ("极光小镇", "sparkles", "夜空会跳舞。", "极光落下，小镇成了光的舞台。", .medium),
                ("沙漠星城", "star.fill", "沙里有座城。", "沙丘下透出光，星城从传说里醒来。", .medium),
                ("观星台", "eye.fill", "有人一直望着天。", "穹顶开启，萤火飞向银河——故事还在继续。", .layered)
            ])
        ]
        var result: [Landmark] = []
        var id = 0
        for (region, items) in catalog {
            for (slot, item) in items.enumerated() {
                result.append(Landmark(id: id, region: region, slot: slot,
                                       name: NSLocalizedString(item.0, comment: ""), symbol: item.1,
                                       intro: NSLocalizedString(item.2, comment: ""),
                                       revealLine: NSLocalizedString(item.3, comment: ""),
                                       levelCount: item.4.levelCount))
                id += 1
            }
        }
        return result
    }()
}

/// 玩家档案（千人千面）：故乡名 + 是否完成开局引导。用 UserDefaults 持久化，不碰定位权限。
final class PlayerProfile: ObservableObject {
    static let shared = PlayerProfile()

    @Published var hometown: String {
        didSet { UserDefaults.standard.set(hometown, forKey: hometownKey) }
    }
    @Published var hasOnboarded: Bool {
        didSet { UserDefaults.standard.set(hasOnboarded, forKey: onboardKey) }
    }
    /// M40：规则新手引导是否看过。独立于开局引导——老用户升级后也能补看一次。
    @Published var hasSeenRulesGuide: Bool {
        didSet { UserDefaults.standard.set(hasSeenRulesGuide, forKey: rulesKey) }
    }

    private let hometownKey = "ff_hometown"
    private let onboardKey = "ff_has_onboarded"
    private let rulesKey = "ff_has_seen_rules"

    private init() {
        hometown = UserDefaults.standard.string(forKey: hometownKey) ?? "萤火溪谷"
        hasOnboarded = UserDefaults.standard.bool(forKey: onboardKey)
        hasSeenRulesGuide = UserDefaults.standard.bool(forKey: rulesKey)
    }

    /// 在揭幕旁白末尾追加故乡句，制造"这是我的故事"的代入感。
    /// 不依赖旁白里恰好有某个词——每处揭幕都稳定带上玩家命名。
    /// M49：原来直接拼中文字面量，Text 走 verbatim，en/es/fr 下漏中文。
    /// 改为查三语模板（key「%@ 从%@出发的光，又远了一寸。」）；
    /// 故乡名若用默认「萤火溪谷」则一并本地化，玩家自定义名字原样保留
    /// （strings 里查不到该 key，NSLocalizedString 返回原值）。
    func personalized(_ line: String) -> String {
        let home = NSLocalizedString(hometown, comment: "")
        return String(format: NSLocalizedString("%@ 从%@出发的光，又远了一寸。", comment: ""),
                      line, home)
    }
}

/// 每日题完成态（M37）：今日是否完成、最佳用时、连续天数、累计完成。
///
/// 为什么要有这一层：旧的「今晚的萤火」通关后卡片和没做过一模一样——
/// 全球同题比时间、连续打卡这两个零买量产品最便宜的回访杠杆全丢了。
/// 做完要有回报（最佳用时），连续天数驱动次日回来；但不锁"一天一次"——
/// 无账号体系的休闲产品锁不住（清缓存即可绕过），手滑退出也该能重来。
///
/// 口径与 `dailyPuzzle()` 一致：按本地日期分天。
final class DailyRecord: ObservableObject {
    static let shared = DailyRecord()

    /// key = yyyy-MM-dd，value = 当日最佳用时（秒）。有 key 即代表当天完成过。
    @Published private(set) var bestByDay: [String: Double]
    @Published private(set) var streak: Int
    @Published private(set) var totalCompletions: Int

    private let bestKey = "ff_daily_best"
    private let streakKey = "ff_daily_streak"
    private let totalKey = "ff_daily_total"
    private let lastDayKey = "ff_daily_last_day"
    private var lastDay: String?

    private init() {
        let d = UserDefaults.standard
        bestByDay = d.dictionary(forKey: bestKey) as? [String: Double] ?? [:]
        streak = d.integer(forKey: streakKey)
        totalCompletions = d.integer(forKey: totalKey)
        lastDay = d.string(forKey: lastDayKey)
    }

    static func dayKey(_ date: Date = Date()) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    func isDone(_ date: Date = Date()) -> Bool { bestByDay[Self.dayKey(date)] != nil }
    func best(_ date: Date = Date()) -> Double? { bestByDay[Self.dayKey(date)] }

    /// 只在通关（result.won）时调用。同日重玩只刷新最佳用时、不重复计数。
    func record(seconds: Double, date: Date = Date()) {
        let key = Self.dayKey(date)
        let d = UserDefaults.standard
        if let old = bestByDay[key] {
            if seconds < old {
                bestByDay[key] = seconds
                d.set(bestByDay, forKey: bestKey)
            }
        } else {
            bestByDay[key] = seconds
            d.set(bestByDay, forKey: bestKey)
        }

        // 连续天数：昨天做过 → +1；同日 → 不动；断档 → 重置为 1。
        if lastDay != key {
            streak = (lastDay.flatMap { dayDistance(from: $0, to: key) }) == 1 ? streak + 1 : 1
            lastDay = key
            totalCompletions += 1
            d.set(streak, forKey: streakKey)
            d.set(totalCompletions, forKey: totalKey)
            d.set(key, forKey: lastDayKey)
        }
    }

    /// 用于设置页/结果页的统一时间格式，避免各处重复写。
    static func timeText(_ seconds: Double) -> String {
        let t = max(0, Int(seconds))
        return String(format: "%02d:%02d", t / 60, t % 60)
    }

    private func dayDistance(from a: String, to b: String) -> Int? {
        guard let da = date(from: a), let db = date(from: b) else { return nil }
        let cal = Calendar.current
        return cal.dateComponents([.day], from: cal.startOfDay(for: da),
                                   to: cal.startOfDay(for: db)).day
    }

    private func date(from key: String) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var comps = DateComponents()
        comps.year = parts[0]; comps.month = parts[1]; comps.day = parts[2]
        return Calendar.current.date(from: comps)
    }
}

/// 确定性伪随机数生成器（SplitMix64）。
struct SplitMix64 {
    private var state: UInt64
    init(seed: Int) { state = UInt64(bitPattern: Int64(seed)) }
    mutating func next() -> UInt64 {
        state = state &+ 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
