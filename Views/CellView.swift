import SwiftUI

/// 单个格子渲染（对应方案 5.1.1 光状态分层 L0-L3）。
/// 光不是唯一信息载体：强弱禁区除透明度外，另加实线/虚线边框（无障碍 5.1.5）。
///
/// M9：所有派生尺寸统一走 `size.ffSafe`（`s`），从根上消除负 frame；
/// 落子诞生特效改为画在虫体之上、并加一层整格暖光闪，让"点亮一只萤火虫"在真机上真的看得见。
struct CellView: View {
    let mark: CellMark
    let regionID: Int
    let isStrongForbidden: Bool
    let isWeakForbidden: Bool
    let isConflict: Bool
    /// 滑动笔画经过的格子预览高亮
    let isStrokePreview: Bool
    /// 这一笔是「擦除」（经过的格子全都已标记）而非「补标」，预览用冷色区分
    var isStrokeErasePreview: Bool = false
    let glowEnabled: Bool
    let size: CGFloat

    @State private var breathing = false
    /// 落子诞生微动效：仅在「非 fly → fly」那一瞬播一次
    @State private var isBirthing = false
    @State private var ringScale: CGFloat = 0.35
    @State private var ringOpacity: Double = 0
    @State private var flashOpacity: Double = 0
    @State private var birthPop: CGFloat = 1

    private var s: CGFloat { size.ffSafe }
    private var isTwilight: Bool { Theme.mode == .twilight }
    private var regionColor: Color {
        Theme.regionColors[regionID % Theme.regionColors.count]
    }

    var body: some View {
        ZStack {
            // 区域底色。M10：薄暮改用「白色外描边 + 极淡深色内描边 + 轻投影」，
            // 旧版的黑色内描边让浅底上的彩色块边缘发脏、相邻区域糊成一片。
            RoundedRectangle(cornerRadius: s * 0.14)
                .fill(regionColor.opacity(isTwilight ? 1.0 : 0.96))
                .overlay(
                    RoundedRectangle(cornerRadius: s * 0.14)
                        .stroke(isTwilight ? Color.white.opacity(0.78) : regionColor,
                                lineWidth: isTwilight ? 1.6 : 2)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: s * 0.14)
                        .stroke(Color.black.opacity(isTwilight ? 0.09 : 0.32),
                                lineWidth: isTwilight ? 0.8 : 1)
                        .padding(1)
                )
                .shadow(color: Color.black.opacity(isTwilight ? 0.10 : 0),
                        radius: isTwilight ? 2 : 0, y: isTwilight ? 1 : 0)

            // 弱禁区（同行/列/区）：虚线边框 + 柔光
            if glowEnabled && isWeakForbidden && mark != .fly {
                RoundedRectangle(cornerRadius: s * 0.14)
                    .stroke(Theme.weakForbidden.opacity(0.7), style: StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
                    .padding(2)
            }

            // 强禁区（八邻域）：实线边框 + 冷警示
            if glowEnabled && isStrongForbidden && mark != .fly {
                RoundedRectangle(cornerRadius: s * 0.14)
                    .stroke(Theme.strongForbidden.opacity(0.85), lineWidth: 2)
                    .padding(1.5)
            }

            // 玩家排除点：实心点 + 外发光 + 描边。
            // 薄暮下用「白色发光 + 白色细边」把深墨点从彩色块里托出来，图例仍是实心深点。
            if mark == .crossed {
                Circle()
                    .fill(isTwilight ? Color.white.opacity(0.55) : Theme.crossed.opacity(0.35))
                    .frame(width: s * 0.34, height: s * 0.34)
                    .blur(radius: s * 0.06)
                Circle()
                    .fill(Theme.crossed)
                    .frame(width: s * 0.22, height: s * 0.22)
                    .overlay(
                        Circle().stroke(isTwilight ? Color.white.opacity(0.85) : Color.black.opacity(0.45),
                                        lineWidth: max(0.9, s * 0.028))
                    )
            }

            // 滑动笔画预览：补标=暖白亮圈；擦除=冷灰蓝 + 小叉，避免玩家误判这一笔会做什么
            if isStrokePreview {
                let tint: Color = isStrokeErasePreview ? Theme.weakForbidden : .white
                RoundedRectangle(cornerRadius: s * 0.14)
                    .fill(tint.opacity(0.14))
                    .overlay(
                        RoundedRectangle(cornerRadius: s * 0.14)
                            .stroke(tint.opacity(0.9), lineWidth: 2)
                    )
                if isStrokeErasePreview {
                    Image(systemName: "xmark")
                        .font(.system(size: s * 0.17, weight: .bold))
                        .foregroundColor(tint.opacity(0.9))
                } else {
                    Circle()
                        .fill(tint.opacity(0.9))
                        .frame(width: s * 0.18, height: s * 0.18)
                }
            }

            // 萤火虫（M6）：头/双翅/身/发光尾，与结算汇聚动画共用同一只虫
            if mark == .fly {
                FireflyCreature(size: s * 0.86)
                    .scaleEffect(breathing ? 1.04 : 1.0)
                    .scaleEffect(birthPop)

                // 诞生特效放在虫体之上（M9：之前被虫体光晕盖住，视觉上几乎看不出来）
                if isBirthing {
                    // 整格暖光闪一下：0.3s 内从 30% 衰减到 0
                    RoundedRectangle(cornerRadius: s * 0.14)
                        .fill(Theme.glowStrong.opacity(flashOpacity * 0.32))
                        .allowsHitTesting(false)
                    // 扩散光环
                    Circle()
                        .stroke(Theme.glowStrong.opacity(0.95), lineWidth: max(2, s * 0.045))
                        .frame(width: s * 0.62, height: s * 0.62)
                        .scaleEffect(ringScale)
                        .opacity(ringOpacity)
                    // 尾灯爆闪
                    Circle()
                        .fill(Color.white.opacity(0.95))
                        .frame(width: s * 0.34, height: s * 0.34)
                        .offset(y: s * 0.22)
                        .blur(radius: s * 0.07)
                        .opacity(flashOpacity)
                }
            }

            // M14 冲突态：错误反馈的唯一视觉载体（底部红色横幅已删）。
            // 取舍：不整格铺满红 —— 那样既「重」，又把区域颜色盖掉，玩家还得重新辨认这是哪片区域。
            //
            // M15 重做：旧版用「两层不同字号 xmark 叠加」做白边红心，
            // 但 SF Symbol 的 intrinsic frame 含 ascender/descender，字号不同时
            // 字形视觉中心相对 frame 中心的比例也不同 → 白色大号整体下沉，
            // 红色小号盖住上半、白色底层从下半露出，加上 y=1 的向下阴影，
            // 就成了用户看到的「上面红、下面白」的半截渐变 ✕。
            // 更糟的是形状失去原子性：0.62s 的瞬时反馈里，玩家先要分辨「这是不是一个 ✕」。
            //
            // 现在改为「一个不透明承载面 + 一个单色单一字形」：
            //  · 白圆章把 8 种区域色 / 深浅两套主题全部压成统一底色，红色只出现在 ✕ 上；
            //  · ✕ 完整、单一、无叠加，色觉障碍用户也能靠形状识别；
            //  · 红框降权为细描边，只负责标出「是这一格」，不与圆章抢注意力。
            if isConflict {
                RoundedRectangle(cornerRadius: s * 0.14)
                    .fill(Color.black.opacity(0.34))
                RoundedRectangle(cornerRadius: s * 0.14)
                    .stroke(Color.red.opacity(0.88), lineWidth: max(1.6, s * 0.038))
                ZStack {
                    // M16 减重：不透明承载面保留（8 色 × 双主题下唯一能保证对比度底的方案），
                    // 但把白章从实心印章感降到 0.88 / s*0.56——对比底线不变，贴纸感减轻。
                    // X 字号仍 s*0.32，圆章缩小后 X 相对占比更大，读感更接近旧版大 X。
                    Circle()
                        .fill(Color.white.opacity(0.88))
                    Circle()
                        .stroke(Color.black.opacity(0.18), lineWidth: max(0.8, s * 0.018))
                    Image(systemName: "xmark")
                        .font(.system(size: s * 0.32, weight: .heavy))
                        .foregroundColor(.red)
                }
                .frame(width: s * 0.56, height: s * 0.56)
                .shadow(color: Color.black.opacity(0.28), radius: 3, y: 1)
                .transition(.scale(scale: 0.68).combined(with: .opacity))
            }
        }
        .frame(width: s, height: s)
        .onAppear {
            let dur = TuneConfig.shared.breathDuration
            withAnimation(.easeInOut(duration: dur).repeatForever(autoreverses: true)) {
                breathing = true
            }
        }
        .onChange(of: mark) { oldMark, newMark in
            // 只在真正"找到/放下"一只萤火虫时播；撤销后重新落子同样会播
            guard oldMark != .fly, newMark == .fly else { return }
            isBirthing = true
            ringScale = 0.35
            ringOpacity = 1.0
            flashOpacity = 0.95
            birthPop = 0.55
            withAnimation(.easeOut(duration: 0.58)) {
                ringScale = 1.95
                ringOpacity = 0
            }
            withAnimation(.easeOut(duration: 0.32)) { flashOpacity = 0 }
            withAnimation(.spring(response: 0.34, dampingFraction: 0.5)) { birthPop = 1 }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 620_000_000)
                isBirthing = false
            }
        }
        // M14：红 ✕ 是唯一错误载体，给一记轻弹入；动画只作用于本格 ZStack，
        // CellView 的 frame 已固定，不会向外传播布局变化。
        .animation(.spring(response: 0.20, dampingFraction: 0.62), value: isConflict)
    }
}
