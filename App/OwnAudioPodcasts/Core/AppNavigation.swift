import SwiftUI

extension EnvironmentValues {
    /// The path of the navigation stack a view sits in, so a tile can push exactly one screen.
    @Entry var navigationPath: Binding<NavigationPath>?
}

/// A navigation stack that owns its path and hands it down, with every screen the app pushes.
struct AppNavigationStack<Root: View>: View {
    @ViewBuilder let root: () -> Root
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            root().appDestinations()
        }
        .environment(\.navigationPath, $path)
    }
}

/// Opens `value` on the stack, from a row that holds several of these. A list row with more than
/// one `NavigationLink` in it fires every link on a tap: one category tile pushed every category,
/// and Back walked through all of them. A plain button only fires itself.
struct PushLink<Value: Hashable, Label: View>: View {
    @Environment(\.navigationPath) private var path
    let value: Value
    @ViewBuilder let label: () -> Label

    var body: some View {
        if let path {
            Button { path.wrappedValue.append(value) } label: { label().contentShape(Rectangle()) }
                .buttonStyle(.plain)
        } else {
            NavigationLink(value: value, label: label).buttonStyle(.plain)
        }
    }
}
