import SwiftUI

extension AppLanguage {
  private var identifier: String? {
    switch self {
    case .system: nil
    case .english: "en"
    case .simplifiedChinese: "zh-Hans"
    case .traditionalChinese: "zh-Hant"
    }
  }

  var title: Text {
    switch self {
    case .system: Text("System")
    case .english: Text(verbatim: "English")
    case .simplifiedChinese: Text(verbatim: "简体中文")
    case .traditionalChinese: Text(verbatim: "繁體中文")
    }
  }

  var locale: Locale { identifier.map { Locale(identifier: $0) } ?? .autoupdatingCurrent }

  // SwiftUI resolves Text through the locale environment. Errors, strings
  // handed to UIKit and LocalAuthentication also need the matching bundle.
  func localized(_ key: String.LocalizationValue) -> String {
    let bundle = identifier.flatMap { Bundle.main.url(forResource: $0, withExtension: "lproj") }
      .flatMap(Bundle.init(url:)) ?? .main
    return String(localized: key, bundle: bundle, locale: locale)
  }
}

extension AppAccent {
  /// Match the core's saved color families. Use a darker ink for light
  /// backgrounds and a lighter one in dark mode. System keeps the OS tint.
  private var palette: (title: LocalizedStringKey, light: UInt32, dark: UInt32)? {
    switch self {
    case .defaultThemeColor: nil
    case .red: ("Red", 0xBE2334, 0xFF777B)
    case .pink: ("Pink", 0xBE165F, 0xFF80AE)
    case .purple: ("Purple", 0x9031AC, 0xDE94FF)
    case .deepPurple: ("Deep Purple", 0x6A40B6, 0xBEA1FF)
    case .indigo: ("Indigo", 0x464DAC, 0xA5ACFF)
    case .blue: ("Blue", 0x005BC1, 0x72ABFF)
    case .lightBlue: ("Light Blue", 0x006A99, 0x70CCFF)
    case .cyan: ("Cyan", 0x006E7F, 0x53DEEE)
    case .teal: ("Teal", 0x006B60, 0x5DD9C5)
    case .green: ("Green", 0x23712E, 0x79DA87)
    case .lightGreen: ("Light Green", 0x476B1D, 0xACDD72)
    case .lime: ("Lime", 0x5D6800, 0xD1DE57)
    case .yellow: ("Yellow", 0x786100, 0xFFDF54)
    case .amber: ("Amber", 0x885600, 0xFFC154)
    case .orange: ("Orange", 0xA04600, 0xFFA267)
    case .deepOrange: ("Deep Orange", 0xB2340D, 0xFF8966)
    case .brown: ("Brown", 0x784B37, 0xE1AD93)
    case .grey: ("Gray", 0x5E5E62, 0xBEBEC3)
    case .blueGrey: ("Blue Gray", 0x475E6A, 0xA7C6D7)
    }
  }

  var title: LocalizedStringKey { palette?.title ?? "System" }

  var tint: Color? {
    guard let palette else { return nil }
    let light = palette.light
    let dark = palette.dark
    return Color(uiColor: UIColor { traits in
      let rgb = traits.userInterfaceStyle == .dark ? dark : light
      return UIColor(red: CGFloat(rgb >> 16) / 255,
                     green: CGFloat((rgb >> 8) & 255) / 255,
                     blue: CGFloat(rgb & 255) / 255, alpha: 1)
    })
  }
}
