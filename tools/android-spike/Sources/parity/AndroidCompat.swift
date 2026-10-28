#if os(Android)
import Foundation

// Android has no String Catalogs; the Kotlin UI owns user-facing text.
extension String {
    init(localized value: String) { self = value }
}
#endif
