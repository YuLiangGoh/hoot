#if DEBUG
    import Foundation

    extension DemoWorkspace.Builder {
        /// track-api for `mixed`: its four changes, with `src/routes/user.ts` a real edit of committed
        /// code rather than a new file, so its diff (Phase 11) has hunks, context and both kinds of line.
        func trackAPI() async throws -> URL {
            let repo = try await clone("track-api", files: ["src/routes/user.ts": Self.userRoute], changes: 0, ahead: 2)
            // A second branch that touched user.ts, so switching to it hits local-changes protection.
            try await git(["switch", "-q", "-c", "feat/rate-limit", "origin/main"], in: repo)
            try write("// rate limit\n" + Self.userRoute, to: "src/routes/user.ts", in: repo)
            try await commitAll("Add rate limit", in: repo)
            try await git(["switch", "-q", "main"], in: repo)
            let paths = Self.samplePaths
            for index in 0 ..< 4 {
                try write("edited \(index)\nmore\n", to: paths[index], in: repo)
            }
            try write(Self.editedUserRoute, to: "src/routes/user.ts", in: repo)
            return repo
        }

        static let userRoute = """
        import { Router } from "express"
        import { db } from "../db"
        import { cache } from "../cache"

        export const users = Router()

        export async function loadUser(id) {
          const cached = cache.get(id)
          if (cached) return cached
          const user = await db.users.find(id)
          cache.set(id, user)
          return user
        }

        users.get("/:id", async (req, res) => {
          const user = await loadUser(req.params.id)
          res.json(user)
        })

        """

        static let editedUserRoute = """
        import { Router } from "express"
        import { db } from "../db"
        import { cache } from "../cache"
        import { NotFound } from "../errors"

        export const users = Router()

        export async function loadUser(id) {
          const cached = cache.get(id)
          if (cached) return cached
          const user = await db.users.findOne({ id, deleted: false })
          if (!user) throw new NotFound(`user ${id}`)
          cache.set(id, user)
          return user
        }

        users.get("/:id", async (req, res) => {
          const user = await loadUser(req.params.id)
          res.json({ user })
        })

        """
    }
#endif
