import AVFoundation
import AVKit
import SwiftUI

enum VideoDisplayMode: String, CaseIterable {
    case fit = "Fit"
    case fill = "Fill"
    var gravity: AVLayerVideoGravity { self == .fit ? .resizeAspect : .resizeAspectFill }
    var contentMode: ContentMode { self == .fit ? .fit : .fill }
}

/// iPhone controls only. CarPlay uses Apple's system video player and templates.
struct VideoDisplayControls: View {
    @Binding var mode: VideoDisplayMode
    @Binding var fullscreen: Bool
    let close: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { sizingButtons; windowButtons }
            VStack(spacing: 8) {
                HStack(spacing: 8) { sizingButtons }
                HStack(spacing: 8) { windowButtons }
            }
        }
        .padding(10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(CarStreamTheme.cyan.opacity(0.35)) }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var sizingButtons: some View {
        control("Fit", "rectangle.dashed", selected: mode == .fit) { mode = .fit }
        control("Fill", "viewfinder", selected: mode == .fill) { mode = .fill }
    }
    @ViewBuilder private var windowButtons: some View {
        control(fullscreen ? "Exit Fullscreen" : "Fullscreen",
                fullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") {
            fullscreen.toggle()
        }
        control("Close", "xmark", action: close)
    }

    private func control(_ title: String, _ icon: String, selected: Bool = false,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.title3)
                Text(title).font(.caption.weight(.semibold))
            }
            .foregroundStyle(selected ? CarStreamTheme.cyan : .white)
            .frame(minWidth: 56, maxWidth: .infinity, minHeight: 52)
            .padding(.horizontal, 3)
            .background(selected ? CarStreamTheme.blue.opacity(0.18) : .clear,
                        in: RoundedRectangle(cornerRadius: 12))
        }
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

struct VideoRoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = true
        view.tintColor = .white
        view.activeTintColor = .cyan
        return view
    }
    func updateUIView(_ view: AVRoutePickerView, context: Context) { }
}
