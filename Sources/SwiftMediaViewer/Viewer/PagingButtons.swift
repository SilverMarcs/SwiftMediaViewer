#if os(macOS) || os(tvOS)
import SwiftUI

/// Previous and next, which the arrow keys press too on the Mac.
struct PagingButtons: View {
    @Binding var index: Int
    let count: Int

    var body: some View {
        if count > 1 {
            HStack {
                button("Previous", systemImage: "chevron.left", key: .leftArrow) { index -= 1 }
                    .disabled(index == 0)
                Spacer()
                button("Next", systemImage: "chevron.right", key: .rightArrow) { index += 1 }
                    .disabled(index == count - 1)
            }
            .labelStyle(.iconOnly)
            .padding(.horizontal)
        }
    }

    private func button(_ title: LocalizedStringKey, systemImage: String, key: KeyEquivalent, action: @escaping () -> Void) -> some View {
        Button(title, systemImage: systemImage, action: action)
            #if os(tvOS)
            .buttonStyle(.bordered)
            #else
            .controlSize(.extraLarge)
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .keyboardShortcut(key, modifiers: [])
            #endif
    }
}
#endif
