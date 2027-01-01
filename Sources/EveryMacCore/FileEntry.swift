import Foundation

/// High-level file category used for quick filtering in the UI.
public enum FileCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case all = "all"
    case folder = "folder"
    case document = "document"
    case image = "image"
    case video = "video"
    case audio = "audio"
    case archive = "archive"
    case application = "application"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .all: return "全部"
        case .folder: return "文件夹"
        case .document: return "文档"
        case .image: return "图片"
        case .video: return "视频"
        case .audio: return "音频"
        case .archive: return "压缩包"
        case .application: return "应用"
        }
    }

    public var systemImage: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .folder: return "folder"
        case .document: return "doc.text"
        case .image: return "photo"
        case .video: return "film"
        case .audio: return "music.note"
        case .archive: return "doc.zipper"
        case .application: return "app"
        }
    }

    public static func classify(extensionLower: String, isDirectory: Bool) -> FileCategory {
        if extensionLower == "app" {
            return .application
        }
        if isDirectory {
            return .folder
        }
        if documentExtensions.contains(extensionLower) { return .document }
        if imageExtensions.contains(extensionLower) { return .image }
        if videoExtensions.contains(extensionLower) { return .video }
        if audioExtensions.contains(extensionLower) { return .audio }
        if archiveExtensions.contains(extensionLower) { return .archive }
        return .all
    }

    private static let documentExtensions: Set<String> = [
        "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "txt", "md", "markdown",
        "rtf", "csv", "pages", "numbers", "key", "epub", "wps", "odt", "ods", "odp",
        "json", "xml", "yaml", "yml", "html", "htm", "log", "tex"
    ]

    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "bmp", "tiff", "tif",
        "svg", "ico", "icns", "raw", "cr2", "nef", "arw", "psd", "ai", "avif"
    ]

    private static let videoExtensions: Set<String> = [
        "mp4", "mov", "mkv", "avi", "wmv", "flv", "webm", "m4v", "mpeg", "mpg",
        "ts", "3gp", "rmvb", "ogv"
    ]

    private static let audioExtensions: Set<String> = [
        "mp3", "wav", "flac", "aac", "m4a", "ogg", "wma", "aiff", "aif", "opus",
        "alac", "mid", "midi"
    ]

    private static let archiveExtensions: Set<String> = [
        "zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz", "dmg", "iso", "pkg", "zst"
    ]
}

/// Compact indexed filesystem entry stored in memory.
public struct FileEntry: Sendable, Hashable {
    public let path: String
    public let name: String
    public let lowerName: String
    public let parentPath: String
    public let extensionLower: String
    public let isDirectory: Bool
    public let size: Int64
    public let modifiedTimestamp: Int64
    public let category: FileCategory

    public init(
        path: String,
        name: String,
        parentPath: String,
        isDirectory: Bool,
        size: Int64,
        modifiedTimestamp: Int64
    ) {
        self.path = path
        self.name = name
        let lower = name.lowercased()
        self.lowerName = lower
        self.parentPath = parentPath

        let ext: String
        if let dotIdx = lower.lastIndex(of: "."), dotIdx != lower.startIndex {
            let afterDot = lower.index(after: dotIdx)
            ext = afterDot < lower.endIndex ? String(lower[afterDot...]) : ""
        } else {
            ext = ""
        }
        self.extensionLower = ext
        self.isDirectory = isDirectory
        self.size = size
        self.modifiedTimestamp = modifiedTimestamp
        self.category = FileCategory.classify(extensionLower: ext, isDirectory: isDirectory)
    }

    public var modifiedDate: Date {
        Date(timeIntervalSince1970: TimeInterval(modifiedTimestamp))
    }

    public var isHidden: Bool {
        name.hasPrefix(".")
    }

    public var url: URL {
        URL(fileURLWithPath: path, isDirectory: isDirectory)
    }
}

/// Configuration for which directories to index and what to skip.
public struct IndexConfiguration: Codable, Equatable, Sendable {
    public var roots: [String]
    public var excludedDirectoryNames: [String]
    public var excludedPathPrefixes: [String]
    public var includeHiddenFiles: Bool
    public var skipBundleContents: Bool

    public init(
        roots: [String],
        excludedDirectoryNames: [String],
        excludedPathPrefixes: [String],
        includeHiddenFiles: Bool = false,
        skipBundleContents: Bool = true
    ) {
        self.roots = roots
        self.excludedDirectoryNames = excludedDirectoryNames
        self.excludedPathPrefixes = excludedPathPrefixes
        self.includeHiddenFiles = includeHiddenFiles
        self.skipBundleContents = skipBundleContents
    }

    public static func `default`() -> IndexConfiguration {
        let home = NSHomeDirectory()
        var roots = [home, "/Applications"]
        if FileManager.default.fileExists(atPath: "/System/Applications") {
            roots.append("/System/Applications")
        }

        // Automatically include mounted external volumes (skip root symlink).
        if let volumes = try? FileManager.default.contentsOfDirectory(atPath: "/Volumes") {
            for volume in volumes {
                let full = "/Volumes/\(volume)"
                if let dest = try? FileManager.default.destinationOfSymbolicLink(atPath: full), dest == "/" {
                    continue
                }
                if !volume.hasPrefix(".") {
                    roots.append(full)
                }
            }
        }

        return IndexConfiguration(
            roots: roots,
            excludedDirectoryNames: Self.defaultExcludedDirectoryNames,
            excludedPathPrefixes: Self.defaultExcludedPathPrefixes(home: home),
            includeHiddenFiles: false,
            skipBundleContents: true
        )
    }

    public static let defaultExcludedDirectoryNames: [String] = [
        ".Trash",
        ".git",
        ".Spotlight-V100",
        ".fseventsd",
        ".DocumentRevisions-V100",
        ".TemporaryItems",
        "node_modules",
        "__pycache__",
        ".DerivedData",
        "DerivedData",
        ".cache",
        ".npm",
        ".bun",
        ".pnpm-store",
        ".venv",
        "venv",
        "Pods",
        ".next",
        ".nuxt",
        ".turbo",
        ".build",
        ".swiftpm",
        ".vite",
        ".parcel-cache",
        ".svelte-kit",
        ".pytest_cache",
        ".mypy_cache",
        ".ruff_cache",
        ".gradle",
        ".tmp",
        ".system_generated"
    ]

    public static func defaultExcludedPathPrefixes(home: String = NSHomeDirectory()) -> [String] {
        [
            "\(home)/Library/Caches",
            "\(home)/Library/Logs",
            "\(home)/Library/Application Support",
            "\(home)/Library/HTTPStorages",
            "\(home)/Library/Preferences",
            "\(home)/Library/SyncedPreferences",
            "\(home)/Library/CloudKit",
            "\(home)/Library/Keychains",
            "\(home)/Library/Accounts",
            "\(home)/Library/Assistant",
            "\(home)/Library/Containers",
            "\(home)/Library/Group Containers",
            "\(home)/Library/Developer",
            "\(home)/Library/Metadata",
            "\(home)/Library/Saved Application State",
            "\(home)/Library/WebKit",
            "\(home)/Library/Mail",
            "\(home)/Library/Messages",
            "\(home)/Library/Safari",
            "\(home)/Library/Cookies",
            "\(home)/Library/Biome",
            "\(home)/Library/Suggestions",
            "\(home)/Library/Trial",
            "\(home)/Library/pnpm",
            "\(home)/Library/Python",
            "\(home)/Library/Android",
            "\(home)/.cache",
            "\(home)/.npm",
            "\(home)/.bun",
            "\(home)/.cargo",
            "\(home)/.rustup",
            "\(home)/.gradle",
            "\(home)/.m2",
            "\(home)/.local/share",
            "\(home)/.local/state",
            "\(home)/.nvm",
            "\(home)/.pyenv",
            "\(home)/.conda",
            "\(home)/.ollama",
            "\(home)/.huggingface",
            "/Library/Caches",
            "/private/var",
            "/System/Volumes"
        ]
    }
}
