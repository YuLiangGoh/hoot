#if DEBUG
    import Foundation
    import HootGit

    extension DemoWorkspace {
        /// Builds the `graph` scenario (Phase 19): one repository with 20,000 commits, multiple active branches,
        /// annotated and lightweight tags, regular merges, and an octopus merge, plus a commit-graph file.
        static func makeGraph(builder: Builder) async throws -> [URL] {
            let repoDir = builder.base.appendingPathComponent("monorepo-graph", isDirectory: true)
            try FileManager.default.createDirectory(at: repoDir, withIntermediateDirectories: true)
            _ = try await builder.runner.run(["init", "-q", "-b", "main"], in: repoDir, readOnly: false)
            _ = try await builder.runner.run(["config", "core.commitGraph", "true"], in: repoDir, readOnly: false)
            _ = try await builder.runner.run(["config", "gc.auto", "0"], in: repoDir, readOnly: false)

            try FastImportGraph(gitURL: builder.runner.executableURL, directory: repoDir, totalCommits: 20000).run()
            _ = try await builder.runner.run(["checkout", "-q", "main"], in: repoDir, readOnly: false)
            _ = try await builder.runner.run(["commit-graph", "write", "--reachable"], in: repoDir, readOnly: false)
            return [repoDir]
        }
    }

    private final class FastImportGraph {
        private let gitURL: URL
        private let directory: URL
        private let totalCommits: Int
        private let baseTime = 1_700_000_000
        private let authors = [
            ("Ada Lovelace", "ada@hoot.invalid"),
            ("Grace Hopper", "grace@hoot.invalid"),
            ("Alan Turing", "alan@hoot.invalid"),
            ("Margaret Hamilton", "margaret@hoot.invalid"),
        ]
        private var buffer = Data()
        private var handle: FileHandle?
        private var mark = 2
        private var mainTip = 2
        private var count = 0

        init(gitURL: URL, directory: URL, totalCommits: Int) {
            self.gitURL = gitURL
            self.directory = directory
            self.totalCommits = totalCommits
            buffer.reserveCapacity(1 << 19)
        }

        func run() throws {
            let process = Process()
            process.executableURL = gitURL
            process.arguments = ["fast-import", "--quiet"]
            process.currentDirectoryURL = directory
            let inPipe = Pipe()
            process.standardInput = inPipe
            let exit = ProcessExit(of: process)
            try process.run()
            handle = inPipe.fileHandleForWriting

            emitInitialCommit()
            emitHistoryBody()
            emitOctopusMerge()
            flush(force: true)
            try handle?.close()
            exit.wait()
            guard process.terminationStatus == 0 else {
                throw GitError(kind: .unknown, command: ["fast-import"], exitCode: process.terminationStatus)
            }
        }

        private func emitInitialCommit() {
            let readme = "# Monorepo\n"
            emit("blob\nmark :1\ndata \(readme.utf8.count)\n\(readme)\n")
            let msg = "Initial commit"
            emit("""
            commit refs/heads/main
            mark :\(mark)
            author Ada Lovelace <ada@hoot.invalid> \(baseTime) +0000
            committer Ada Lovelace <ada@hoot.invalid> \(baseTime) +0000
            data \(msg.utf8.count)
            \(msg)
            M 100644 :1 README.md

            """)
            mainTip = mark
            mark += 1
            count = 1
        }

        private func emitHistoryBody() {
            var featureIndex = 0
            var activeBranches = 0
            let bodyLimit = max(totalCommits - 12, 10)

            while count < bodyLimit {
                if count % 40 == 0, bodyLimit - count > 6 {
                    featureIndex += 1
                    emitFeatureBranch(index: featureIndex, activeBranches: &activeBranches)
                } else {
                    emitMainCommit()
                }
                if count % 1000 == 0 {
                    emitTag(number: count / 1000)
                }
            }
        }

        private func emitFeatureBranch(index featureIndex: Int, activeBranches: inout Int) {
            var featTip = mainTip
            for step in 1 ... 3 {
                let (name, email) = authors[(count + step) % authors.count]
                let timestamp = baseTime + count * 60
                let msg = "feat(graph): step \(step) of feature \(featureIndex)"
                emit("""
                commit refs/heads/tmp-feat
                mark :\(mark)
                author \(name) <\(email)> \(timestamp) +0000
                committer \(name) <\(email)> \(timestamp) +0000
                data \(msg.utf8.count)
                \(msg)
                from :\(featTip)

                """)
                featTip = mark
                mark += 1
                count += 1
            }
            if activeBranches < 8, featureIndex % 40 == 0 {
                activeBranches += 1
                emit("reset refs/heads/feature/branch-\(activeBranches)\nfrom :\(featTip)\n\n")
            } else {
                let timestamp = baseTime + count * 60
                let msg = "Merge branch 'feature/\(featureIndex)' into main"
                emit("""
                commit refs/heads/main
                mark :\(mark)
                author Ada Lovelace <ada@hoot.invalid> \(timestamp) +0000
                committer Ada Lovelace <ada@hoot.invalid> \(timestamp) +0000
                data \(msg.utf8.count)
                \(msg)
                from :\(mainTip)
                merge :\(featTip)

                """)
                mainTip = mark
                mark += 1
                count += 1
            }
        }

        private func emitMainCommit() {
            let (name, email) = authors[count % authors.count]
            let timestamp = baseTime + count * 60
            let msg = "fix(core): update module \(count)"
            emit("""
            commit refs/heads/main
            mark :\(mark)
            author \(name) <\(email)> \(timestamp) +0000
            committer \(name) <\(email)> \(timestamp) +0000
            data \(msg.utf8.count)
            \(msg)
            from :\(mainTip)

            """)
            mainTip = mark
            mark += 1
            count += 1
        }

        private func emitTag(number: Int) {
            let msg = "Release v0.\(number).0"
            let timestamp = baseTime + count * 60
            emit("""
            tag v0.\(number).0
            from :\(mainTip)
            tagger Ada Lovelace <ada@hoot.invalid> \(timestamp) +0000
            data \(msg.utf8.count)
            \(msg)

            """)
        }

        private func emitOctopusMerge() {
            var octoTips: [Int] = []
            for idx in 1 ... 3 {
                let timestamp = baseTime + (count + idx) * 60
                let msg = "feat(octo-\(idx)): parallel branch \(idx)"
                emit("""
                commit refs/heads/octo/\(idx)
                mark :\(mark)
                author Grace Hopper <grace@hoot.invalid> \(timestamp) +0000
                committer Grace Hopper <grace@hoot.invalid> \(timestamp) +0000
                data \(msg.utf8.count)
                \(msg)
                from :\(mainTip)

                """)
                octoTips.append(mark)
                mark += 1
            }
            let octoMsg = "Merge octopus branches octo/1, octo/2 and octo/3"
            let timestamp = baseTime + (count + 5) * 60
            emit("""
            commit refs/heads/main
            mark :\(mark)
            author Ada Lovelace <ada@hoot.invalid> \(timestamp) +0000
            committer Ada Lovelace <ada@hoot.invalid> \(timestamp) +0000
            data \(octoMsg.utf8.count)
            \(octoMsg)
            from :\(mainTip)
            merge :\(octoTips[0])
            merge :\(octoTips[1])
            merge :\(octoTips[2])

            """)
            mainTip = mark
            emit("reset refs/remotes/origin/main\nfrom :\(mainTip)\n\n")
            emit("reset refs/heads/tmp-feat\nfrom :\(mainTip)\n\n")
        }

        private func emit(_ text: String) {
            buffer.append(contentsOf: text.utf8)
            flush(force: false)
        }

        private func flush(force: Bool) {
            guard force || buffer.count >= (1 << 18), !buffer.isEmpty else { return }
            handle?.write(buffer)
            buffer.removeAll(keepingCapacity: true)
        }
    }
#endif
