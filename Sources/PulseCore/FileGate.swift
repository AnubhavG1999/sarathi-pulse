import Foundation

public struct FileStamp: Equatable, Sendable {
    public var mtime: TimeInterval
    public var size: Int64
    public var inode: UInt64

    public static func of(_ url: URL) -> FileStamp? {
        var st = stat()
        guard stat(url.path, &st) == 0 else { return nil }
        let m = TimeInterval(st.st_mtimespec.tv_sec) + TimeInterval(st.st_mtimespec.tv_nsec) / 1e9
        return FileStamp(mtime: m, size: Int64(st.st_size), inode: UInt64(st.st_ino))
    }
}
