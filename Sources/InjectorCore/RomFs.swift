import Foundation

/// IVFC RomFS images (3dbrew: RomFS): a level 3 file system under a SHA-256 hash tree of 0x1000
/// blocks. Files are keyed by "/dir/name". Port of ciaGoober's RomFs.cs (MIT), which uses
/// makerom's entry order so a built image matches makerom's for the same files.
enum RomFs {
    private static let blockLog = 12
    private static let block = 1 << blockLog
    private static let headerSize = 0x60
    private static let ivfcHeaderSize: UInt32 = 0x5C
    private static let level3HeaderSize = 0x28
    private static let dirEntrySize = 0x18
    private static let fileEntrySize = 0x20
    private static let unused: UInt32 = 0xFFFF_FFFF

    /// Reads every file of a RomFS image (from a donor the user picked). Every offset is checked and
    /// every entry is visited once, so a damaged or crafted image gives an error, not a crash or hang.
    static func read(_ image: [UInt8]) throws -> [String: [UInt8]] {
        let damaged = InjectorError("RomFS is beschadigd.")
        guard image.starts(withASCII: "IVFC"), image.count >= headerSize else {
            throw InjectorError("Geen RomFS-image.")
        }
        let masterSize = Int(image.u32(0x08))
        let shift = Int(image.u32(0x4C))
        guard (1...30).contains(shift), masterSize <= image.count else { throw damaged }
        let start = align(headerSize + masterSize, 1 << shift)
        guard start <= image.count else { throw damaged }
        let level3 = Array(image[start...])
        func u32(_ at: Int) throws -> UInt32 {
            guard at >= 0, at <= level3.count - 4 else { throw damaged }
            return level3.u32(at)
        }
        func int64(_ at: Int) throws -> Int {
            guard at >= 0, at <= level3.count - 8, let value = Int(exactly: level3.u64(at)) else { throw damaged }
            return value
        }
        func name(_ entry: Int, _ fixedSize: Int, _ lengthField: Int) throws -> String {
            let length = Int(try u32(entry + lengthField))
            let begin = entry + fixedSize
            guard length <= 0x400, length % 2 == 0, begin <= level3.count - length else { throw damaged }
            let units = stride(from: begin, to: begin + length, by: 2).map { level3.u16($0) }
            return String(decoding: units, as: UTF16.self)
        }
        let dirMeta = Int(try u32(0x0C))
        let fileMeta = Int(try u32(0x1C))
        let data = Int(try u32(0x24))
        var files: [String: [UInt8]] = [:]
        var seenDirs: Set<UInt32> = [0], seenFiles: Set<UInt32> = []
        var pending: [(offset: UInt32, path: String)] = [(0, "/")]
        while let dir = pending.popLast() {
            let entry = dirMeta + Int(dir.offset)
            var file = try u32(entry + 0x0C)
            while file != unused {
                guard seenFiles.insert(file).inserted else { throw damaged }
                let fileEntry = fileMeta + Int(file)
                let offset = try int64(fileEntry + 0x08), size = try int64(fileEntry + 0x10)
                guard offset <= level3.count - data, size <= level3.count - data - offset else { throw damaged }
                let begin = data + offset
                files[dir.path + (try name(fileEntry, fileEntrySize, 0x1C))] = Array(level3[begin..<(begin + size)])
                file = try u32(fileEntry + 0x04)
            }
            var child = try u32(entry + 0x08)
            while child != unused {
                guard seenDirs.insert(child).inserted else { throw damaged }
                let childEntry = dirMeta + Int(child)
                pending.append((child, dir.path + (try name(childEntry, dirEntrySize, 0x14)) + "/"))
                child = try u32(childEntry + 0x04)
            }
        }
        return files
    }

    /// Level 3 first, then levels 1 and 2, each block aligned; the master hash follows the header.
    static func build(_ files: [String: [UInt8]]) throws -> [UInt8] {
        let level3 = try buildLevel3(files)
        let level2 = hashLevel(level3)
        let level1 = hashLevel(level2)
        let master = hashLevel(level1)
        let level2Logical = align(level1.count, block)
        let level3Logical = align(level2Logical + level2.count, block)

        var header = [UInt8](zeros: headerSize)
        header.put(Array("IVFC".utf8), at: 0)
        header.put32(0x10000, at: 0x04)
        header.put32(UInt32(master.count), at: 0x08)
        let levels = [(0, level1.count), (level2Logical, level2.count), (level3Logical, level3.count)]
        for (i, level) in levels.enumerated() {
            let field = 0x0C + i * 0x18
            header.put64(UInt64(level.0), at: field)
            header.put64(UInt64(level.1), at: field + 0x08)
            header.put32(UInt32(blockLog), at: field + 0x10)
        }
        header.put32(ivfcHeaderSize, at: 0x54)
        var image = header + master
        for level in [level3, level1, level2] {
            image += [UInt8](zeros: pad(image.count, to: block))
            image += level
        }
        image += [UInt8](zeros: pad(image.count, to: block))
        return image
    }

    /// Case-insensitive name order like makerom; names that differ only in case stay apart.
    private static func nameOrder(_ a: String, _ b: String) -> Bool {
        let ua = Array(a.uppercased().utf16), ub = Array(b.uppercased().utf16)
        if ua != ub { return ua.lexicographicallyPrecedes(ub) }
        return Array(a.utf16).lexicographicallyPrecedes(Array(b.utf16))
    }

    private final class Dir {
        let name: String
        weak var parent: Dir?
        var dirs: [String: Dir] = [:]
        var files: [String: [UInt8]] = [:]
        var offset: UInt32 = 0
        var firstFile: UInt32 = RomFs.unused

        init(_ name: String, _ parent: Dir?) {
            self.name = name
            self.parent = parent
        }

        var sortedDirs: [Dir] { dirs.keys.sorted(by: RomFs.nameOrder).map { dirs[$0]! } }
        var sortedFiles: [(String, [UInt8])] { files.keys.sorted(by: RomFs.nameOrder).map { ($0, files[$0]!) } }
    }

    private struct FileEntry {
        let parent: Dir
        let name: String
        let data: [UInt8]
        let offset: UInt32
        let dataOffset: Int
    }

    private static func buildLevel3(_ files: [String: [UInt8]]) throws -> [UInt8] {
        let root = Dir("", nil)
        for (path, data) in files {
            let parts = path.split(separator: "/").map(String.init)
            guard let last = parts.last else { throw InjectorError("Ongeldig RomFS-pad: \(path)") }
            var node = root
            for part in parts.dropLast() {
                if let next = node.dirs[part] {
                    node = next
                } else {
                    let next = Dir(part, node)
                    node.dirs[part] = next
                    node = next
                }
            }
            node.files[last] = data
        }

        // Directory entries breadth-first and files depth-first, like makerom.
        var dirs: [Dir] = []
        var queue: [Dir] = [root]
        var dirMetaSize: UInt32 = 0
        while !queue.isEmpty {
            let node = queue.removeFirst()
            dirs.append(node)
            node.offset = dirMetaSize
            dirMetaSize += entrySize(node.name, dirEntrySize)
            queue += node.sortedDirs
        }
        var fileList: [FileEntry] = []
        var fileMetaSize: UInt32 = 0
        var dataSize = 0
        var depthFirst: [Dir] = [root]
        while let node = depthFirst.popLast() {
            depthFirst += node.sortedDirs.reversed()
            for (name, data) in node.sortedFiles {
                if node.firstFile == unused { node.firstFile = fileMetaSize }
                // Empty files get offset 0 and take no data space, like makerom.
                let offset = data.isEmpty ? 0 : align(dataSize, 0x10)
                fileList.append(FileEntry(parent: node, name: name, data: data, offset: fileMetaSize,
                                          dataOffset: offset))
                fileMetaSize += entrySize(name, fileEntrySize)
                if !data.isEmpty { dataSize = offset + data.count }
            }
        }

        var dirHash = [UInt32](repeating: unused, count: bucketCount(dirs.count))
        var fileHash = [UInt32](repeating: unused, count: bucketCount(fileList.count))
        var dirMeta = [UInt8](zeros: Int(dirMetaSize))
        for node in dirs {
            let parent = node.parent?.offset ?? 0
            var sibling = unused
            if let owner = node.parent {
                let siblings = owner.sortedDirs
                if let index = siblings.firstIndex(where: { $0 === node }), index + 1 < siblings.count {
                    sibling = siblings[index + 1].offset
                }
            }
            let child = node.sortedDirs.first?.offset ?? unused
            let bucket = Int(hashName(parent, node.name) % UInt32(dirHash.count))
            let rawName = utf16le(node.name)
            let entry = Int(node.offset)
            dirMeta.putWords([parent, sibling, child, node.firstFile, dirHash[bucket],
                              UInt32(rawName.count)], at: entry)
            dirMeta.put(rawName, at: entry + dirEntrySize)
            dirHash[bucket] = node.offset
        }
        var fileMeta = [UInt8](zeros: Int(fileMetaSize))
        for (i, file) in fileList.enumerated() {
            let sibling = i + 1 < fileList.count && fileList[i + 1].parent === file.parent
                ? fileList[i + 1].offset : unused
            let bucket = Int(hashName(file.parent.offset, file.name) % UInt32(fileHash.count))
            let rawName = utf16le(file.name)
            let entry = Int(file.offset)
            fileMeta.putWords([file.parent.offset, sibling], at: entry)
            fileMeta.put64(UInt64(file.dataOffset), at: entry + 0x08)
            fileMeta.put64(UInt64(file.data.count), at: entry + 0x10)
            fileMeta.putWords([fileHash[bucket], UInt32(rawName.count)], at: entry + 0x18)
            fileMeta.put(rawName, at: entry + fileEntrySize)
            fileHash[bucket] = file.offset
        }

        let dirHashOffset = level3HeaderSize
        let dirMetaOffset = dirHashOffset + dirHash.count * 4
        let fileHashOffset = dirMetaOffset + dirMeta.count
        let fileMetaOffset = fileHashOffset + fileHash.count * 4
        let dataStart = align(fileMetaOffset + fileMeta.count, 0x10)
        var level3 = [UInt8](zeros: dataStart + dataSize)
        level3.putWords([UInt32(level3HeaderSize), UInt32(dirHashOffset), UInt32(dirHash.count * 4),
                         UInt32(dirMetaOffset), UInt32(dirMeta.count), UInt32(fileHashOffset),
                         UInt32(fileHash.count * 4), UInt32(fileMetaOffset), UInt32(fileMeta.count),
                         UInt32(dataStart)], at: 0)
        level3.putWords(dirHash, at: dirHashOffset)
        level3.put(dirMeta, at: dirMetaOffset)
        level3.putWords(fileHash, at: fileHashOffset)
        level3.put(fileMeta, at: fileMetaOffset)
        for file in fileList where !file.data.isEmpty {
            level3.put(file.data, at: dataStart + file.dataOffset)
        }
        return level3
    }

    /// SHA-256 of every 0x1000 block, the last one zero-padded.
    private static func hashLevel(_ data: [UInt8]) -> [UInt8] {
        var hashes: [UInt8] = []
        var start = 0
        while start < data.count {
            var chunk = Array(data[start..<min(start + block, data.count)])
            if chunk.count < block { chunk += [UInt8](zeros: block - chunk.count) }
            hashes += chunk.sha256
            start += block
        }
        return hashes
    }

    private static func hashName(_ parent: UInt32, _ name: String) -> UInt32 {
        var value = parent ^ 123_456_789
        for unit in name.utf16 { value = ((value >> 5) | (value << 27)) ^ UInt32(unit) }
        return value
    }

    private static func bucketCount(_ entries: Int) -> Int {
        if entries < 3 { return 3 }
        if entries < 19 { return entries | 1 }
        var count = entries
        while [2, 3, 5, 7, 11, 13, 17].contains(where: { count % $0 == 0 }) { count += 1 }
        return count
    }

    private static func utf16le(_ text: String) -> [UInt8] {
        text.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }
    }

    private static func entrySize(_ name: String, _ fixedSize: Int) -> UInt32 {
        UInt32(fixedSize + align(name.utf16.count * 2, 4))
    }

    private static func name(_ data: [UInt8], _ entry: Int, _ fixedSize: Int, _ lengthField: Int) -> String {
        let length = Int(data.u32(entry + lengthField))
        let start = entry + fixedSize
        let units = stride(from: start, to: start + length, by: 2).map { data.u16($0) }
        return String(decoding: units, as: UTF16.self)
    }
}
