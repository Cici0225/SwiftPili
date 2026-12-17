import SwiftUI
import UIKit

enum IPadKeyboardComposerLayout {
    static let maxWidth: CGFloat = 600
    static let pillHeight: CGFloat = UnifiedComposerMetrics.barMinHeight
    static let pillHorizontalPadding: CGFloat = UnifiedComposerMetrics.fieldHorizontalPadding
    static let pillVerticalPadding: CGFloat = UnifiedComposerMetrics.fieldVerticalPadding
    static let keyboardBottomSpacing: CGFloat = UnifiedComposerMetrics.keyboardGap
    static let sendButtonVisualDiameter: CGFloat = UnifiedComposerMetrics.sendButtonDiameter
    static let hitTargetSize: CGFloat = UnifiedComposerMetrics.hitTargetSize

    /// Compare against the resting position so moving above a floating keyboard
    /// doesn't immediately make the same keyboard appear to be out of the way.
    static func bottomLift(keyboard: CGRect, safeBounds: CGRect, composer: CGRect) -> CGFloat {
        guard !keyboard.isNull, !keyboard.isEmpty, !safeBounds.isEmpty, !composer.isEmpty else { return 0 }
        let resting = CGRect(x: composer.minX, y: safeBounds.maxY - keyboardBottomSpacing - composer.height,
                             width: composer.width, height: composer.height)
        guard resting.intersects(keyboard) else { return 0 }
        return min(max(0, safeBounds.height - composer.height - keyboardBottomSpacing),
                   max(0, safeBounds.maxY - keyboard.minY))
    }

    /// Always returns `false`: composers stay natively docked inside their own column
    /// and follow the system keyboard safe area instead of spawning a separate DockWindow.
    @MainActor static func usesDock(
        windowSize: CGSize,
        isRegularWidth: Bool = true
    ) -> Bool {
        false
    }
}

extension View {
    @ViewBuilder
    func floatingGlassInputSurface<S: Shape>(
        in shape: S,
        interactive: Bool = true,
        reduceTransparency: Bool
    ) -> some View {
        if reduceTransparency {
            background(AppFill.card, in: shape)
        } else if #available(iOS 26.0, *) {
            glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            background(.regularMaterial, in: shape)
                .shadow(color: .black.opacity(0.14), radius: 12, y: 4)
        }
    }
}

struct FloatingComposerSendButton: View {
    let canSend: Bool
    var isBusy: Bool = false
    var isSendingWithoutCancel: Bool = false
    var accessibilityLabel: LocalizedStringKey = "Send"
    var onSend: () -> Void
    var onCancel: (() -> Void)?

    var body: some View {
        Button {
            if isBusy {
                onCancel?()
            } else if canSend {
                onSend()
            }
        } label: {
            ZStack {
                Circle()
                    .fill(circleFill)
                    .frame(
                        width: IPadKeyboardComposerLayout.sendButtonVisualDiameter,
                        height: IPadKeyboardComposerLayout.sendButtonVisualDiameter
                    )
                if isBusy {
                    ProgressView()
                        .controlSize(.small)
                        .tint(isSendingWithoutCancel ? .white : .secondary)
                } else {
                    Image(systemName: "arrow.up")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(canSend ? AnyShapeStyle(.white) : AnyShapeStyle(.tertiary))
                }
            }
            .frame(
                width: IPadKeyboardComposerLayout.hitTargetSize,
                height: IPadKeyboardComposerLayout.hitTargetSize
            )
            .contentShape(Circle())
        }
        .buttonStyle(.appControl)
        .disabled(isBusy ? (onCancel == nil) : !canSend)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .keyboardShortcut(.return, modifiers: .command)
        .accessibilityLabel(resolvedAccessibilityLabel)
    }

    private var circleFill: AnyShapeStyle {
        if isBusy {
            return isSendingWithoutCancel
                ? AnyShapeStyle(Color.biliAccent.opacity(0.65))
                : AnyShapeStyle(AppFill.inset)
        }
        return canSend ? AnyShapeStyle(Color.biliAccent) : AnyShapeStyle(AppFill.inset)
    }

    private var resolvedAccessibilityLabel: Text {
        if isBusy {
            return onCancel != nil ? Text("Cancel sending") : Text("Sending…")
        }
        return Text(accessibilityLabel)
    }
}
