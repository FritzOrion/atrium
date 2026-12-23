/// The modules in this build, checked and sorted into sidebar order.
@MainActor
public struct ModuleRegistry {
    public enum ValidationError: Error, Equatable, CustomStringConvertible {
        case empty
        case invalidID(ModuleID)
        case duplicateID(ModuleID)
        /// More than one module claims the iPhone's Assistant button.
        case multipleAssistants([ModuleID])
        /// A palette-only module placed anywhere but the iPhone's Library. It would show on iPhone in a
        /// place the sidebar doesn't have.
        case paletteOnlyOutsideLibrary(ModuleID)

        public var description: String {
            switch self {
            case .empty: "No modules are registered."
            case .invalidID(let id): "\"\(id)\" isn't a valid module ID (use lowercase letters, digits and hyphens)."
            case .duplicateID(let id): "Two modules use the ID \"\(id)\"."
            case .multipleAssistants(let ids):
                "Only one module can be the Assistant; these all are: \(ids.map(\.rawValue).joined(separator: ", "))."
            case .paletteOnlyOutsideLibrary(let id):
                "\"\(id)\" is palette-only, so on iPhone it belongs in the Library."
            }
        }
    }

    public struct Section: Identifiable {
        public let group: SidebarGroup
        public let modules: [ModuleDescriptor]
        public var id: SidebarGroup { group }
    }

    /// Every module, in sidebar order: by group, then by order within the group.
    public let modules: [any AtriumModule]
    /// The modules' descriptors, in the same order.
    public let descriptors: [ModuleDescriptor]
    /// The modules shown in the sidebar, in order. The rest are reached from ⌘K and the iPhone Library.
    public let sidebarModules: [ModuleDescriptor]
    private let indexByID: [ModuleID: Int]

    public init(validating modules: [any AtriumModule]) throws(ValidationError) {
        guard !modules.isEmpty else { throw .empty }
        var seen = Set<ModuleID>()
        for descriptor in modules.map(\.descriptor) {
            let id = descriptor.id
            guard id.isValid else { throw .invalidID(id) }
            guard seen.insert(id).inserted else { throw .duplicateID(id) }
            if descriptor.visibility == .paletteOnly && descriptor.phonePlacement != .library {
                throw .paletteOnlyOutsideLibrary(id)
            }
        }
        let sorted = modules.sorted { lhs, rhs in
            let a = lhs.descriptor
            let b = rhs.descriptor
            return (a.group, a.order, a.id) < (b.group, b.order, b.id)
        }
        let descriptors = sorted.map(\.descriptor)
        let assistants = descriptors.filter { $0.phonePlacement == .assistant }.map(\.id)
        guard assistants.count <= 1 else { throw .multipleAssistants(assistants) }

        self.modules = sorted
        self.descriptors = descriptors
        self.sidebarModules = descriptors.filter { $0.visibility == .sidebar }
        self.indexByID = Dictionary(uniqueKeysWithValues: descriptors.enumerated().map { ($1.id, $0) })
    }

    /// The first module in the sidebar. Atrium opens to it.
    public var home: ModuleDescriptor { sidebarModules.first ?? descriptors[0] }

    /// The module behind the iPhone's Assistant button, if this build has one.
    public var assistant: ModuleDescriptor? { descriptors.first { $0.phonePlacement == .assistant } }

    public func module(_ id: ModuleID) -> (any AtriumModule)? {
        indexByID[id].map { modules[$0] }
    }

    public func descriptor(_ id: ModuleID) -> ModuleDescriptor? {
        indexByID[id].map { descriptors[$0] }
    }

    /// The sidebar's groups, each with its modules. Palette-only modules are left out.
    public var sidebarSections: [Section] { Self.sections(of: sidebarModules) }

    /// ⌘1–⌘9 go to the first nine sidebar modules.
    public func shortcutNumber(for id: ModuleID) -> Int? {
        guard let index = sidebarModules.firstIndex(where: { $0.id == id }), index < 9 else { return nil }
        return index + 1
    }

    public func descriptors(placedOnPhone placement: PhonePlacement) -> [ModuleDescriptor] {
        descriptors.filter { $0.phonePlacement == placement }
    }

    /// The modules in one iPhone place, grouped as in the sidebar (the Library lists them this way).
    public func sections(placedOnPhone placement: PhonePlacement) -> [Section] {
        Self.sections(of: descriptors(placedOnPhone: placement))
    }

    private static func sections(of descriptors: [ModuleDescriptor]) -> [Section] {
        SidebarGroup.allCases.compactMap { group in
            let members = descriptors.filter { $0.group == group }
            return members.isEmpty ? nil : Section(group: group, modules: members)
        }
    }
}
