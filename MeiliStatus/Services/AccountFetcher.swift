import Foundation

/// Fetches one account's projects, teams, regions and month-to-date costs.
///
/// Kept deliberately plain (Task handles, values returned rather than mutated across suspension points,
/// no `async let`): an earlier version inside the `@MainActor` model, using `async let` and a task group
/// that wrote into a captured `var`, was miscompiled in Release builds. Costs came back empty, and
/// after a small change it crashed with a corrupted string.
enum AccountFetcher {
    struct Listing {
        var user: CloudUser?
        var teams: [CloudTeam]?
        var regions: [CloudRegion]?
        var projects: [CloudProject]
    }

    struct Costs {
        var values: [String: ProjectCost] = [:]
        var failures: [String] = []
    }

    static func fetch(_ accountId: String, previous: AccountData?) async -> AccountData {
        var data = previous ?? AccountData()
        data.error = nil
        data.signedOut = false

        let token: String
        do {
            token = try await OAuthClient.shared.accessToken(for: accountId)
        } catch OAuthError.notSignedIn {
            data.signedOut = true
            data.error = OAuthError.notSignedIn.errorDescription
            return data
        } catch {
            data.error = error.localizedDescription
            return data
        }
        let api = ManagementAPI(token: token)

        let listing: Listing
        do {
            listing = try await list(api)
        } catch {
            data.error = error.localizedDescription
            return data
        }
        data.projects = listing.projects
        if let user = listing.user { data.user = user }
        if let teams = listing.teams { data.teams = teams }
        if let regions = listing.regions, !regions.isEmpty { data.regions = regions }

        let costs = await monthToDateCosts(api, projects: listing.projects)
        // Keep last refresh's figure for a project whose request failed this time.
        var merged = data.costs.filter { key, _ in listing.projects.contains { $0.id.value == key } }
        for (key, cost) in costs.values { merged[key] = cost }
        data.costs = merged
        data.costError = costs.failures.first
        data.fetchedAt = Date()
        return data
    }

    /// Projects (required) plus user, teams and regions (best effort), fetched in parallel.
    static func list(_ api: ManagementAPI) async throws -> Listing {
        let me = Task { try? await api.me() }
        let teams = Task { try? await api.teams() }
        let regions = Task { try? await api.regions() }
        let projects: [CloudProject]
        do {
            projects = try await api.projects()
        } catch {
            me.cancel(); teams.cancel(); regions.cancel()
            throw error
        }
        let active = projects.filter { !$0.isTerminated }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return Listing(user: await me.value, teams: await teams.value, regions: await regions.value, projects: active)
    }

    /// Each project's estimated cost for the current UTC month so far, fetched in parallel.
    static func monthToDateCosts(_ api: ManagementAPI, projects: [CloudProject]) async -> Costs {
        let month = Formatting.billingMonth()
        let from = Formatting.day.string(from: month.start)
        let to = Formatting.day.string(from: Date())
        let tasks: [(key: String, task: Task<ProjectCost, Error>)] = projects.map { project in
            let id = project.id
            return (id.value, Task { try await api.cost(projectId: id, from: from, to: to) })
        }
        var costs = Costs()
        for (key, task) in tasks {
            do { costs.values[key] = try await task.value }
            catch { costs.failures.append(error.localizedDescription) }
        }
        return costs
    }
}
