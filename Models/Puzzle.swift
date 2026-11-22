import Foundation

/// 题库单题数据契约（对应 M1 生成的 JSONL 每行）。
/// regions 是 size×size 的区号矩阵，solution 是萤火虫坐标 [[row,col]]。
struct Puzzle: Codable, Identifiable, Equatable {
    let id: String
    let size: Int
    let regions: [[Int]]
    let solution: [[Int]]
    let difficulty: Int
    let variant: String
    let techniquesUsed: [String]
    let solveSteps: [SolveStep]
    /// 逻辑推理深度（M35）：解完这题需要做多少次「放置 / 排除」判断。
    /// 难度档只分三级，同档内的深浅全靠它——6×6 的 L3 中位 10 步、8×8 的 L3 中位 12 步，
    /// 铺排按 (difficulty, depth) 排序，每座地标内部因此仍有连续爬坡。
    /// 可选：旧题库没有这个字段，缺失按 0 处理。
    let depth: Int?

    var solutionCells: [GridCell] {
        solution.map { GridCell(row: $0[0], col: $0[1]) }
    }
}

struct SolveStep: Codable, Equatable {
    let type: String      // "place" | "exclude"
    let cell: [Int]
    let reason: String    // T1/T2/T3/T5

    var gridCell: GridCell { GridCell(row: cell[0], col: cell[1]) }
}

struct GridCell: Hashable, Equatable {
    let row: Int
    let col: Int
}

/// 关卡：把题库按尺寸/难度组织成地图节点。
struct Level: Identifiable, Equatable {
    let id: Int           // 关卡序号 0-based
    let puzzle: Puzzle
    var stars: Int        // 用户历史星级 0-3，从 UserDefaults 读

    var size: Int { puzzle.size }
    var difficulty: Int { puzzle.difficulty }
}

/// 每格在游戏中的状态。
enum CellMark: Equatable {
    case empty
    case crossed          // 玩家标记"此处不可能"
    case fly              // 已放置萤火虫
}

/// 单局结算数据。
struct GameResult: Equatable {
    let level: Level
    let stars: Int
    let seconds: Double
    let mistakes: Int
    let isDaily: Bool
    /// M38：竞速关标识——结算页据此显示计时成绩口径。
    let isTimed: Bool
    /// 是否通关。失败（3 心耗尽）时 stars=0 但需与"通关却只得 0 星"区分——独占标识。
    var won: Bool { stars > 0 }
}
