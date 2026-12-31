import SwiftUI

/// For now the iPhone app only exists so the watch app can be installed.
@main
struct PhoneApp: App {
    var body: some Scene {
        WindowGroup {
            VStack(spacing: 12) {
                Text("Pinch Remote").font(.title2.weight(.semibold))
                Text("请在手表上打开 Pinch Remote。")
                    .multilineTextAlignment(.center)
            }
            .padding()
            .preferredColorScheme(.dark)
        }
    }
}
