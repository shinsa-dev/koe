import KoeCore
import SwiftUI

/// What you picked on a frozen screen: a region in that screen's own space, the window it came from, and a note
/// given by `--script` (in use, a note is what you say, heard by the pill).
struct RegionChoice {
    let screen: FrozenScreen
    let region: CGRect
    let source: CaptureSource?
    let note: String
    var voice: VoiceSpan?
    /// Where a comment was pinned, in the screen's own space.
    var pin: CGPoint?
    /// Which comment of the session it is, from 1.
    var number: Int?
    /// The screen wasn't frozen, so the picture is taken when this is attached.
    var live = false
}

/// The state of one screenshot: drag a region or click a window on any frozen screen. The window under the pointer
/// is framed, and the pill says what to do and what the pointer is over.
@MainActor
@Observable
final class RegionPicker {
    enum Stage: Equatable {
        case choosing
        case noting(screen: Int, region: CGRect)
    }

    /// A screenshot waits for you to attach it; a comment pins the spot you click and listens for what you say
    /// about it; a clip starts recording the moment you pick it, and so is a screenshot taken outside a session
    /// (`shot`), as there is nothing to say about it.
    enum Purpose { case screenshot, comment, clip, shot }

    /// Whether picking is the end of it, with no confirm to wait for.
    var takesThePick: Bool { purpose == .clip || purpose == .shot }

    let freeze: Freeze
    let purpose: Purpose
    /// The comments this session already has, so numbers carry on from them.
    let commentsBefore: Int
    var stage: Stage = .choosing {
        didSet {
            guard stage != oldValue else { return }
            guard case .noting = stage else { return onChoosing?() ?? () }
            if takesThePick { submit() } else { onPicked?() }
        }
    }
    /// Something was picked: the pill turns to attaching it.
    @ObservationIgnored var onPicked: (() -> Void)?
    /// You went back to picking, by dragging again after a pick.
    @ObservationIgnored var onChoosing: (() -> Void)?
    /// A click with a screenshot picked: it is attached with what you said.
    @ObservationIgnored var onClickAttach: (() -> Void)?
    /// What the pointer is over while you pick, for the pill to name.
    @ObservationIgnored var onHover: ((String?) -> Void)?
    /// The mouse went down to pick: what you say from here is about what you pick, not only once you let go.
    @ObservationIgnored var onPress: (() -> Void)?
    /// The mouse came up, and whether something is picked now.
    @ObservationIgnored var onPressEnded: ((Bool) -> Void)?
    @ObservationIgnored private var pressing = false
    /// The region being dragged, on the screen at `index`.
    private(set) var dragging: (index: Int, rect: CGRect)?
    /// The window under the pointer while you pick, on the screen at `index` and clipped to it. A comment frames
    /// nothing: it shows the window only once you click.
    private(set) var hovered: (index: Int, rect: CGRect)?
    private var hoveredLabel: String?
    var note = ""
    /// The spot a comment is about, on the screen being noted.
    private(set) var pin: CGPoint?
    /// The comments already saved in this go, so each stays where you left it while you make the next.
    private(set) var saved: [(screen: Int, point: CGPoint)] = []
    private var picked: WindowInfo?
    @ObservationIgnored var onFinish: ((RegionChoice?) -> Void)?
    /// A comment is done because you clicked the next thing: it is saved, and the picker carries on.
    @ObservationIgnored var onCommit: ((RegionChoice) -> Void)?

    init(freeze: Freeze, purpose: Purpose = .screenshot, commentsBefore: Int = 0) {
        self.freeze = freeze
        self.purpose = purpose
        self.commentsBefore = commentsBefore
    }

    func hover(at point: CGPoint?, on index: Int) {
        guard stage == .choosing, dragging == nil else { return }
        let frame = purpose == .comment ? nil : point.flatMap { freeze.windows.frame(at: $0, on: freeze.screens[index].frame) }
        if frame != hovered?.rect || index != hovered?.index { hovered = frame.map { (index, $0) } }
        let label = point.flatMap { freeze.windows.topmost(at: quartz($0, on: index)) }.map { Self.label($0.source) }
        guard label != hoveredLabel else { return }
        hoveredLabel = label
        onHover?(label)
    }

    static func label(_ source: CaptureSource) -> String {
        [source.app, source.window].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · ")
    }

    func drag(from start: CGPoint, to end: CGPoint, on index: Int) {
        if !pressing {
            pressing = true
            onPress?()
        }
        // A comment is a click: dragging means nothing to it, and never drops the one you're saying.
        guard !ScreenGeometry.isClick(from: start, to: end), purpose != .comment else { return }
        if case .noting = stage { stage = .choosing }
        dragging = (index, ScreenGeometry.selection(from: start, to: end).intersection(bounds(of: index)))
    }

    func release(from start: CGPoint, to end: CGPoint, on index: Int) {
        defer {
            dragging = nil
            // Hovering stops while you drag, so a press that picks nothing frames what is under the pointer now.
            if stage == .choosing { hover(at: end, on: index) }
            if pressing {
                pressing = false
                onPressEnded?(stage != .choosing)
            }
        }
        if ScreenGeometry.isClick(from: start, to: end) {
            let window = freeze.windows.topmost(at: quartz(end, on: index))
            let rect = window.map { local($0.frame, on: index) } ?? .zero
            if purpose == .comment {
                // A comment works anywhere: on a window it shows that window, elsewhere the area around the spot.
                // Clicking the next thing finishes the comment you were saying and starts another there.
                if let choice {
                    if case .noting(let screen, _) = stage, let pin { saved.append((screen, pin)) }
                    onCommit?(choice)
                }
                pin = end
                picked = rect.isEmpty ? nil : window
                let next = Stage.noting(screen: index, region: rect.isEmpty ? around(end, on: index) : rect)
                if stage == next { onPicked?() } else { stage = next }
                return
            }
            // With something picked, a click anywhere attaches it, as a click keeps a comment. Dragging picks again.
            if case .noting = stage {
                onClickAttach?()
                return
            }
            guard let window, !rect.isEmpty else { return }
            picked = window
            stage = .noting(screen: index, region: rect)
        } else if let dragging, dragging.rect.width >= 2, dragging.rect.height >= 2 {
            picked = nil
            pin = nil
            stage = .noting(screen: index, region: dragging.rect)
        }
    }

    /// The pins of the ⌘⇧-clicks just before this one, so they stay and the new pin comes out from behind the last.
    func carry(_ pins: [(screen: Int, point: CGPoint)]) {
        saved = pins
    }

    /// For `--script`: a click at `point` on the first screen, with its note.
    func preset(click point: CGPoint, note: String?, on index: Int = 0) {
        release(from: point, to: point, on: index)
        self.note = note ?? ""
    }

    /// For `--script`: a region on the first screen, as if dragged.
    func preset(_ region: CGRect, note: String?) {
        stage = .noting(screen: 0, region: region.intersection(bounds(of: 0)))
        self.note = note ?? ""
    }

    var sourceLabel: String? {
        guard case .noting(let index, let region) = stage, let source = source(for: region, on: index) else { return nil }
        return Self.label(source)
    }

    /// Which comment of the session is being said, from 1.
    var commentNumber: Int { commentsBefore + saved.count + 1 }

    func submit(voice: VoiceSpan? = nil) {
        guard var choice else { return }
        choice.voice = voice
        finish(choice)
    }

    /// What is picked now, if anything.
    private var choice: RegionChoice? {
        guard case .noting(let index, let region) = stage else { return nil }
        return RegionChoice(screen: freeze.screens[index], region: region, source: source(for: region, on: index),
                            note: note, pin: pin, number: pin == nil ? nil : commentNumber, live: freeze.isLive)
    }

    func cancel() {
        finish(nil)
    }

    private func finish(_ choice: RegionChoice?) {
        let onFinish = onFinish
        self.onFinish = nil
        onFinish?(choice)
    }

    private func source(for region: CGRect, on index: Int) -> CaptureSource? {
        if let picked { return picked.source }
        let origin = freeze.screens[index].frame.origin
        if let window = freeze.windows.source(of: region.offsetBy(dx: origin.x, dy: origin.y)) { return window.source }
        return freeze.frontApp.map { CaptureSource(app: $0) }
    }

    private func around(_ point: CGPoint, on index: Int) -> CGRect {
        CGRect(x: point.x - 320, y: point.y - 200, width: 640, height: 400).intersection(bounds(of: index))
    }

    func bounds(of index: Int) -> CGRect {
        CGRect(origin: .zero, size: freeze.screens[index].frame.size)
    }

    private func quartz(_ point: CGPoint, on index: Int) -> CGPoint {
        let origin = freeze.screens[index].frame.origin
        return CGPoint(x: point.x + origin.x, y: point.y + origin.y)
    }

    private func local(_ rect: CGRect, on index: Int) -> CGRect {
        ScreenGeometry.local(rect, on: freeze.screens[index].frame) ?? .zero
    }
}

/// One screen, dimmed from the moment the tool opens except for what you drag or picked. Frozen, it shows the
/// screen as it was; live, it is clear and the screen moves on underneath.
struct RegionPickerView: View {
    let picker: RegionPicker
    let index: Int
    /// A ⌘⇧-click comment: the same marks over the live screen, which keeps every click.
    var passive = false
    @State private var dragStart: CGPoint?
    /// The mark as drawn: it springs from one rect to the next, so the window's frame shrinks into a drag.
    @State private var shown: Mark?

    var body: some View {
        let screen = picker.freeze.screens[index]
        ZStack(alignment: .topLeading) {
            if !picker.freeze.isLive && !passive {
                Image(decorative: screen.image, scale: CGFloat(screen.image.width) / max(1, screen.frame.width))
                    .resizable()
            }
            Dim(cutout: shown?.rect)
            if let shown {
                Highlight(rect: shown.rect)
                if shown.showsSize { SizeChip(rect: shown.rect) }
            }
            if case .noting(let screenIndex, _) = picker.stage, screenIndex == index, let pin = picker.pin {
                // A new pin each time, drawn under the saved ones: it comes out from behind the comment before
                // it and travels to where you clicked.
                ArrivingPin(number: picker.commentNumber, from: origin(of: pin))
                    .position(pin)
                    .id(picker.saved.count)
                    .transition(.identity)
            }
            ForEach(Array(picker.saved.enumerated()), id: \.offset) { number, comment in
                if comment.screen == index {
                    Pin(number: picker.commentsBefore + number + 1).position(comment.point).transition(.identity)
                }
            }
        }
        .frame(width: screen.frame.width, height: screen.frame.height, alignment: .topLeading)
        .onChange(of: highlight, initial: true) { old, new in
            // A mark that moves to another springs, so the window's frame shrinks into the drag; one that appears or
            // goes does so at once, never from a corner, and a drag follows the pointer exactly.
            if let old, let new, old != new, !(old.showsSize && new.showsSize) {
                withAnimation(.spring(duration: 0.22, bounce: 0)) { shown = new }
            } else {
                shown = new
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                picker.drag(from: value.startLocation, to: value.location, on: index)
            }
            .onEnded { value in
                picker.release(from: value.startLocation, to: value.location, on: index)
            })
        .onContinuousHover { phase in
            switch phase {
            case .active(let point): picker.hover(at: point, on: index)
            case .ended: picker.hover(at: nil, on: index)
            }
        }
        .pointerStyle(picker.stage == .choosing ? .rectSelection : nil)
        .allowsHitTesting(!passive)
    }

    /// How far back the last comment on this screen is from `pin`; nothing for the first one.
    private func origin(of pin: CGPoint) -> CGSize {
        guard let last = picker.saved.last(where: { $0.screen == index }) else { return .zero }
        return CGSize(width: last.point.x - pin.x, height: last.point.y - pin.y)
    }

    private struct Mark: Equatable {
        var rect: CGRect
        var showsSize = false
    }

    private var highlight: Mark? {
        if case .noting(let screenIndex, let region) = picker.stage {
            return screenIndex == index ? Mark(rect: region) : nil
        }
        if let dragging = picker.dragging { return dragging.index == index ? Mark(rect: dragging.rect, showsSize: true) : nil }
        if !passive, let hovered = picker.hovered, hovered.index == index { return Mark(rect: hovered.rect) }
        return nil
    }
}

private struct Dim: View, Animatable {
    var cutout: CGRect?

    nonisolated var animatableData: CGRect.AnimatableData {
        get { cutout?.animatableData ?? CGRect.zero.animatableData }
        set { cutout?.animatableData = newValue }
    }

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Palette.scrim))
            if let cutout {
                context.blendMode = .destinationOut
                context.fill(Path(cutout), with: .color(Palette.shadow))
            }
        }
        .compositingGroup()
        .allowsHitTesting(false)
    }
}

/// Where a comment points, carrying its number in the session. Every pin looks the same, saved or being said.
/// The white ring sits inside a dark hairline, so it reads on white pages as well as dark ones.
struct Pin: View {
    let number: Int

    var body: some View {
        ZStack {
            Circle().fill(Palette.shadow.opacity(0.45))
            Circle().fill(Palette.onAction).padding(1)
            Circle().fill(Palette.action).padding(2.5)
            Text("\(number)")
                .font(Font(Typography.sans(10, .semibold)).monospacedDigit())
                .foregroundStyle(Palette.onAction)
        }
        .frame(width: 22, height: 22)
        .allowsHitTesting(false)
    }
}

/// The pin of the comment being said. It comes out from behind the one before it and moves to its own spot; the
/// first one swells in where you clicked. Moved before it is placed, so it never slides in from a corner of the screen.
private struct ArrivingPin: View {
    let number: Int
    let from: CGSize
    @State private var landed = false

    var body: some View {
        Pin(number: number)
            .scaleEffect(landed ? 1 : 0.6)
            .opacity(landed || from != .zero ? 1 : 0)
            .offset(landed ? .zero : from)
            .onAppear { withAnimation(.spring(duration: 0.27, bounce: 0.2)) { landed = true } }
    }
}

private struct Highlight: View {
    let rect: CGRect

    var body: some View {
        Rectangle()
            .strokeBorder(Palette.action, lineWidth: 2)
            .frame(width: rect.width, height: rect.height)
            .offset(x: rect.minX, y: rect.minY)
            .allowsHitTesting(false)
    }
}

private struct SizeChip: View {
    let rect: CGRect

    var body: some View {
        Text("\(Int(rect.width)) × \(Int(rect.height))")
            .font(Typography.meta.monospacedDigit())
            .foregroundStyle(Palette.fg4)
            .padding(.horizontal, 6)
            .frame(height: 20)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Palette.border, lineWidth: 1))
            .offset(x: rect.minX, y: max(4, rect.minY - 26))
            .allowsHitTesting(false)
    }
}
