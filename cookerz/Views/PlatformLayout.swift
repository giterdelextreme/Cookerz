import SwiftUI

/// Layout helpers that adapt the iPhone screens to the Mac. Each is a no-op on iPhone.
extension View {
    /// macOS: caps the content at a comfortable reading width and centres it in wide windows.
    func readableWidth(_ maxWidth: CGFloat = 760) -> some View {
        #if os(macOS)
        frame(maxWidth: maxWidth)
            .frame(maxWidth: .infinity)
        #else
        self
        #endif
    }
}

extension View {
    /// macOS: lets a list fill the whole window, with roomy side margins,
    /// instead of a narrow centred column with empty space either side.
    func macFullWidthList() -> some View {
        #if os(macOS)
        listStyle(.inset)
            .contentMargins(.horizontal, 28, for: .scrollContent)
        #else
        self
        #endif
    }
}

extension View {
    /// macOS: `List` resets its rows to its own 13 pt font, so the larger font must be applied to
    /// the content *inside* the list. Don't also set the same font above the list: SwiftUI then
    /// treats this one as unchanged and drops it, leaving the rows at 13 pt.
    func listRowFont() -> some View {
        #if os(macOS)
        font(.platformBody)
        #else
        self
        #endif
    }
}

extension Font {
    /// Default text on the Mac: 15 pt instead of 13. An explicit size is needed: macOS lists
    /// replace any `.body`-based font (even a scaled one) with their own row font.
    static var platformBody: Font {
        #if os(macOS)
        .system(size: 15)
        #else
        .body
        #endif
    }

    /// Text styles are about 2 pt smaller on macOS than iPhone's defaults (body is 13 pt);
    /// this scales them up a little there. iPhone keeps following the user's Dynamic Type size.
    var platformScaled: Font {
        #if os(macOS)
        scaled(by: 15.0 / 13.0)
        #else
        self
        #endif
    }
}

/// The navigation stack at the root of every sheet. On macOS it gives the sheet a sensible
/// size (sheets otherwise shrink to their content) and grouped, centred forms.
struct SheetNavigationStack<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        NavigationStack {
            content
        }
        #if os(macOS)
        .formStyle(.grouped)
        .font(.platformBody)
        .frame(minWidth: 480, idealWidth: 560, minHeight: 420, idealHeight: 640)
        #endif
    }
}

