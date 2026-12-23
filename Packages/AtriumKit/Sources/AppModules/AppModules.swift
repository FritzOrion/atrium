import AIHub
import Dashboard
import DesignGallery
import ModuleKit
import Placeholders

/// The modules in this build. Adding a module means adding it here; the shell doesn't change (spike C7).
@MainActor
public enum AppModules {
    /// Every module. The registry sorts them into sidebar order.
    public static var all: [any AtriumModule] {
        [TodayModule(), AssistantModule(), GalleryModule()] + PlaceholderCatalog.all
    }

    /// The checked list. An invalid list stops the app at launch; `AppModulesTests` catch it before that.
    public static func makeRegistry() -> ModuleRegistry {
        do {
            return try ModuleRegistry(validating: all)
        } catch {
            fatalError("Atrium's module list is invalid: \(error)")
        }
    }
}
