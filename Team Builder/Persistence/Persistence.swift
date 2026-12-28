//
//  Persistence.swift
//  Team Builder
//
//  Created by David Storey on 3/27/24.
//

import CoreData

class CoreDataStack: ObservableObject {
    static let shared = CoreDataStack()

    lazy var persistentContainer: NSPersistentContainer = {
        let container = NSPersistentContainer(name: "PersistedPlayer")

        container.persistentStoreDescriptions.forEach { description in
            description.shouldMigrateStoreAutomatically = true
            description.shouldInferMappingModelAutomatically = true
        }

        container.loadPersistentStores { _, error in
            if let error {
                fatalError("Failed to load persistent stores: \(error.localizedDescription)")
            }
        }
        return container
    }()

    private init() { }
}

extension CoreDataStack {
    
    func save() {
        guard persistentContainer.viewContext.hasChanges else { return }
        
        do {
            try persistentContainer.viewContext.save()
        } catch {
            print("Failed to save the context:", error.localizedDescription)
        }
    }
    
    func save(player: PersistedPlayer) {
        persistentContainer.viewContext.insert(player)
    }
    
    func delete(item: PersistedPlayer) {
        persistentContainer.viewContext.delete(item)
        save()
    }
    
    func save(roster: Roster) {
        let context = persistentContainer.viewContext
        context.perform {
            do {
                _ = try roster.upsert(in: context)
                try context.save()
            } catch {
                print("Failed to save roster:", error.localizedDescription)
            }
        }
    }

    func fetchRosters() -> [Roster] {
        let context = persistentContainer.viewContext
        let request: NSFetchRequest<PersistedRoster> = PersistedRoster.fetchRequest()

        do {
            // Sort numerically by name ("Team 2" before "Team 10") so teams always load in the same order.
            // Done in memory because Core Data sort descriptors on SQLite stores don't support localizedStandardCompare.
            return try context.fetch(request)
                .map { $0.toModelRoster() }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        } catch {
            print("Failed to fetch rosters:", error.localizedDescription)
            return []
        }
    }

    func deleteRoster(id: UUID) {
        let context = persistentContainer.viewContext
        context.perform {
            do {
                let request: NSFetchRequest<PersistedRoster> = PersistedRoster.fetchRequest()
                request.fetchLimit = 1
                request.predicate = NSPredicate(format: "id == %@", id.uuidString)

                if let roster = try context.fetch(request).first {
                    context.delete(roster)
                    try context.save()
                }
            } catch {
                print("Failed to delete roster:", error.localizedDescription)
            }
        }
    }
    
    func replaceSavedTeams(with rosters: [Roster]) {
        let context = persistentContainer.viewContext
        context.perform {
            do {
                // Only one set of teams is kept: delete any persisted roster not in the current set.
                let currentIDs = Set(rosters.map { $0.id.uuidString })
                let fetch: NSFetchRequest<PersistedRoster> = PersistedRoster.fetchRequest()
                let existing = try context.fetch(fetch)
                existing
                    .filter { !currentIDs.contains($0.id ?? "") }
                    .forEach { context.delete($0) }

                // Upsert the current rosters (updates player membership for rosters that already exist).
                for roster in rosters {
                    _ = try roster.upsert(in: context)
                }

                if context.hasChanges {
                    try context.save()
                }
            } catch {
                print("Failed to replace saved teams:", error.localizedDescription)
            }
        }
    }
}
