import SwiftUI
import UIKit

@main
struct PrettifyPhoneApp: App {
    @StateObject private var model = PhoneAppModel()
    @AppStorage(AppearanceKeys.accent) private var accent = PrettifyAccentOption.spotify.rawValue

    init() {
        Self.applyFigtreeToSystemBars()
    }

    var body: some Scene {
        WindowGroup {
            PrettifyRedesignRootView()
                .environmentObject(model)
                .preferredColorScheme(.dark)
                .font(PrettifyFont.text(16, weight: .medium))
                .tint(PrettifyAccentOption(rawValue: accent)?.color ?? PrettifyAccentOption.spotify.color)
        }
    }

    /// The few system-drawn bars left (sheets, search fields) use the app's font too.
    private static func applyFigtreeToSystemBars() {
        let navigation = UINavigationBarAppearance()
        navigation.configureWithTransparentBackground()
        navigation.backgroundColor = UIColor(white: 0.07, alpha: 0.96)
        navigation.titleTextAttributes = [.font: PrettifyFont.uiFont(17, weight: .bold), .foregroundColor: UIColor.white]
        navigation.largeTitleTextAttributes = [.font: PrettifyFont.uiFont(32, weight: .bold), .foregroundColor: UIColor.white]
        let buttons = UIBarButtonItemAppearance()
        buttons.normal.titleTextAttributes = [.font: PrettifyFont.uiFont(17, weight: .semibold)]
        navigation.buttonAppearance = buttons
        navigation.doneButtonAppearance = buttons
        UINavigationBar.appearance().standardAppearance = navigation
        UINavigationBar.appearance().scrollEdgeAppearance = navigation
        UINavigationBar.appearance().compactAppearance = navigation

        UITextField.appearance(whenContainedInInstancesOf: [UISearchBar.self]).font = PrettifyFont.uiFont(16, weight: .medium)
        UISegmentedControl.appearance().setTitleTextAttributes([.font: PrettifyFont.uiFont(14, weight: .semibold)], for: .normal)
    }
}
