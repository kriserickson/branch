import AppKit
import Foundation
import Testing
@testable import Branch

struct ExplorerBehaviorTests {
    @MainActor @Test func tabBarStartsHiddenAndRemembersVisibility() throws {
        let suiteName = "BranchTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = ExplorerStore(defaults: defaults)
        #expect(!store.showsTabBar)

        store.toggleTabBar()
        let restored = ExplorerStore(defaults: defaults)
        #expect(restored.showsTabBar)

        restored.toggleTabBar()
        #expect(!ExplorerStore(defaults: defaults).showsTabBar)
    }

    @MainActor @Test func downloadsShowsRecentlyModifiedItemsFirstAcrossNavigation() throws {
        let manager = FileManager.default
        let downloads = try #require(manager.urls(for: .downloadsDirectory, in: .userDomainMask).first)
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let otherDownloads = root.appendingPathComponent("Downloads", isDirectory: true)
        try manager.createDirectory(at: otherDownloads, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        let recent = root.appendingPathComponent("Z recent.txt")
        try Data().write(to: recent)
        try manager.setAttributes([.modificationDate: Date(timeIntervalSince1970: 100)], ofItemAtPath: otherDownloads.path)
        try manager.setAttributes([.modificationDate: Date(timeIntervalSince1970: 200)], ofItemAtPath: recent.path)
        let items = try FileSystemService().contents(of: root, showHidden: false)
        let store = ExplorerStore(startingAt: downloads)
        store.items = items
        #expect(store.selectedTab.sort == .dateModified)
        #expect(!store.selectedTab.sortAscending)
        #expect(store.displayedItems.map(\.name) == ["Z recent.txt", "Downloads"])

        store.navigate(to: otherDownloads)
        #expect(store.selectedTab.sort == .name)
        #expect(store.selectedTab.sortAscending)
        store.setSort(.size)
        store.goBack()
        #expect(store.selectedTab.sort == .dateModified)
        #expect(!store.selectedTab.sortAscending)
        store.setSort(.dateModified)
        store.goForward()
        #expect(store.selectedTab.sort == .size)
        store.goBack()
        #expect(store.selectedTab.sortAscending)
        store.newTab()
        #expect(!store.selectedTab.sortAscending)
    }

    @MainActor @Test func shiftArrowsExtendAndShrinkSelectionInDisplayedOrder() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: root) }
        for name in ["Alpha", "Bravo", "Charlie", "Delta"] {
            try Data().write(to: root.appendingPathComponent(name))
        }
        let store = ExplorerStore(startingAt: root)
        store.items = try FileSystemService().contents(of: root, showHidden: false)
        store.setSort(.name)
        let rows = store.displayedItems
        let urls = rows.map(\.url)
        #expect(rows.map(\.name) == ["Delta", "Charlie", "Bravo", "Alpha"])
        #expect(!store.extendSelection(by: 1))

        store.select(rows[1], modifiers: [])
        #expect(store.extendSelection(by: 1))
        #expect(store.extendSelection(by: 1))
        #expect(store.extendSelection(by: 1))
        #expect(store.selectedTab.selectedURLs == Set(urls[1...3]))
        #expect(store.selectedTab.selectionEndURL == urls[3])

        for _ in 0..<3 { #expect(store.extendSelection(by: -1)) }
        #expect(store.selectedTab.selectedURLs == Set(urls[0...1]))
        #expect(store.selectedTab.selectionAnchorURL == urls[1])

        store.select(rows[3], modifiers: .shift)
        #expect(store.extendSelection(by: -1))
        #expect(store.selectedTab.selectedURLs == Set(urls[1...2]))
    }

    @MainActor @Test func folderTreeRefreshesOnlyForExplicitRefreshesAndMutations() throws {
        let suiteName = "BranchTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let child = root.appendingPathComponent("Child", isDirectory: true)
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ExplorerStore(startingAt: root, defaults: defaults)

        store.setSearchText("query")
        store.navigate(to: child)
        #expect(store.directoryRevision == 0)

        store.reload(refreshingFolderTree: true)
        #expect(store.directoryRevision == 1)

        store.createFolder()
        #expect(store.directoryRevision == 2)
        #expect(FileManager.default.fileExists(atPath: child.appendingPathComponent("Untitled Folder").path))
    }

    @Test func deleteShortcutsLeaveTextEditingAndDialogsAlone() {
        for keyCode: UInt16 in [51, 117] {
            for modifiers: NSEvent.ModifierFlags in [[], .command, [.function, .capsLock]] {
                #expect(FileKeyboardShortcut.shouldTrash(keyCode: keyCode, modifiers: modifiers, isEditingText: false, isPresentingDialog: false, hasSelection: true))
            }
            #expect(!FileKeyboardShortcut.shouldTrash(keyCode: keyCode, modifiers: [], isEditingText: true, isPresentingDialog: false, hasSelection: true))
            #expect(!FileKeyboardShortcut.shouldTrash(keyCode: keyCode, modifiers: [], isEditingText: false, isPresentingDialog: true, hasSelection: true))
            #expect(!FileKeyboardShortcut.shouldTrash(keyCode: keyCode, modifiers: [], isEditingText: false, isPresentingDialog: false, hasSelection: false))
        }
        #expect(!FileKeyboardShortcut.shouldTrash(keyCode: 0, modifiers: [], isEditingText: false, isPresentingDialog: false, hasSelection: true))
    }

    @MainActor @Test func trashConfirmationKeepsItsOriginalTargetsAndColumnsPersist() throws {
        let suiteName = "BranchTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ExplorerStore(startingAt: root, defaults: defaults)
        let target = URL(fileURLWithPath: "/original-folder")
        store.setSelection([target])
        store.requestTrash()
        store.setSelection([])
        #expect(store.pendingTrashURLs == [target])
        #expect(store.showsDeleteConfirmation)
        store.cancelTrash()
        #expect(store.pendingTrashURLs.isEmpty)

        store.setColumn(.resolution, visible: true)
        store.setColumn(.dateTaken, visible: true)
        store.setColumn(.kind, visible: false)
        store.setColumn(.name, visible: false)
        let restored = ExplorerStore(startingAt: root, defaults: defaults)
        #expect(restored.visibleColumns == [.name, .dateModified, .size, .resolution, .dateTaken])
        restored.setSort(.dateTaken)
        #expect(restored.selectedTab.sort == .dateTaken)
        #expect(restored.selectedTab.sortAscending)
        restored.setSort(.dateTaken)
        #expect(!restored.selectedTab.sortAscending)
    }

    @Test func sizeAndMetadataSortingUseTheirValuesAndKeepMissingValuesLast() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: root) }
        func item(_ name: String, directory: Bool = false) throws -> FileItem {
            let url = root.appendingPathComponent(name, isDirectory: directory)
            if directory { try manager.createDirectory(at: url, withIntermediateDirectories: false) }
            else { try Data().write(to: url) }
            return FileItem(url: url, resourceValues: try url.resourceValues(forKeys: [.isDirectoryKey, .localizedNameKey]))
        }
        var small = try item("Z small", directory: true)
        small.folderSize = .complete(100)
        var large = try item("A large", directory: true)
        large.folderSize = .complete(900)
        let pending = try item("Pending", directory: true)
        #expect([pending, large, small].sorted { FileSort.size.precedes($0, $1, ascending: true) }.map(\.name) == [small.name, large.name, pending.name])
        #expect([pending, small, large].sorted { FileSort.size.precedes($0, $1, ascending: false) }.map(\.name) == [large.name, small.name, pending.name])

        var photo = try item("photo.jpg")
        photo.imageMetadata = ImageMetadata(width: 4000, height: 3000, dateTaken: Date(timeIntervalSince1970: 100), cameraModel: "Camera", bitDepth: 24)
        let unknown = try item("unknown.jpg")
        #expect(FileSort.resolution.precedes(photo, unknown, ascending: true))
        #expect(FileSort.resolution.precedes(photo, unknown, ascending: false))
        #expect(FileSort.dateTaken.precedes(photo, unknown, ascending: false))
        #expect(FileSort.size.precedes(small, photo, ascending: false))
    }

    @MainActor @Test func folderSizesArriveInTheBackgroundAndNavigationDiscardsOldResults() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let first = root.appendingPathComponent("First", isDirectory: true)
        let next = root.appendingPathComponent("Next", isDirectory: true)
        try manager.createDirectory(at: first.appendingPathComponent("Old"), withIntermediateDirectories: true)
        try manager.createDirectory(at: next.appendingPathComponent("New"), withIntermediateDirectories: true)
        try Data(repeating: 1, count: 123).write(to: next.appendingPathComponent("New/data"))
        defer { try? manager.removeItem(at: root) }
        let suiteName = "BranchTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = ExplorerStore(startingAt: first, defaults: defaults)
        store.navigate(to: next)
        for _ in 0..<500 {
            if !store.isLoading && !store.isCalculatingFolderSizes { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(store.errorMessage == nil)
        #expect(store.items.map(\.name) == ["New"])
        #expect(store.items.first?.folderSize == .complete(123))
        #expect(!store.isCalculatingFolderSizes)
    }
}
