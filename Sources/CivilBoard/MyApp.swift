import SwiftUI
import UIKit

/// Public entry point so the package can be added as a library
/// (Swift Package) to an App Playground:
/// `import CivilBoard` then use `CivilBoardRootView()` as the root view.
public struct CivilBoardRootView: View {
    public init() {}

    public var body: some View {
        ContentView().preferredColorScheme(.light)
    }
}
