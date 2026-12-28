//
//  ContentViewViewModel.swift
//  Team Builder
//
//  Created by David Storey on 3/27/24.
//

import Foundation
import CoreData
import SwiftUI

class ContentViewViewModel: ObservableObject {
    @Published var playerList: [Player] = []
    @Published var selectedPlayers: Set<Player> = []
    @Published var teams: [Roster] = [] {
        didSet {
            // Auto-save so the displayed teams are always the single saved set.
            // Skipped while restoring from storage to avoid writing back what was just read.
            guard !isLoadingSavedTeams else { return }
            saveCurrentTeams()
        }
    }
    private var isLoadingSavedTeams = false
    public private(set) var bestOptionTeams: (Double, [Roster]) = (10.0, [])
    private var preliminaryTeams: [Roster] = []
    private var maxRating = 0.0
    private var minRating = 10.0
    @Published var playerName: String = ""
    @Published var playerRating: Double = 0.0
    @Published var numberOfTeams: Int = 2
    @Published var ratingVariance = 0.4
    @Published var throwVariance = 0.4
    @Published var cutVariance = 0.4
    @Published var defenseVariance = 0.4
    @Published var useOverall = false
    @Published var teamDiffError = false
    @AppStorage("autoAdjustRatings") var autoAdjustRatings: Bool = false
    @AppStorage("pointsPerRatingUnit") var pointsPerRatingUnit: Double = 1.0
    @AppStorage("adjustmentCurve") var adjustmentCurve: Int = 1
    var iterations = 600
    var teamErrorString = "No teams found with the specified parameters. The best option found has a difference of -0.0"
    private var generationCount = 0
    // Learning rate: fraction of the point-deviation (converted to rating units) applied per game.
    private let adjustmentStrength = 0.1
    static let minRatingBound = 0.1
    static let maxRatingBound = 10.0
    
    private func createTeams() {
        generateTeams()
        guard !preliminaryTeams.isEmpty else { return }
        var totalDiff: Double = 0.0
        var needsNewGen = true
        let appliedRatingVarianceAllowed = ratingLimit()
        while needsNewGen
                && generationCount < iterations {
            generateTeams()

            var (maxRating, minRating) = (0.0, 100.0)
            if useOverall {
                preliminaryTeams.forEach { team in
                    maxRating = max(maxRating, team.averageRating)
                    minRating = min(minRating, team.averageRating)
                }
            } else {
                preliminaryTeams.forEach { team in
                    maxRating = max(maxRating, team.euclideanDistanceFromCenter)
                    minRating = min(minRating, team.euclideanDistanceFromCenter)
                }
            }
            totalDiff = maxRating - minRating
            let currentBestDiff = bestOptionTeams.0

            if totalDiff < currentBestDiff {
                bestOptionTeams = (totalDiff, preliminaryTeams)
            }
            generationCount += 1
            needsNewGen = totalDiff > appliedRatingVarianceAllowed
        }
        teamDiffError = needsNewGen
        if useOverall, teamDiffError {
            teamErrorString = "No teams found with the specified parameters. The best option found has a difference of \(String(format:"%g", bestOptionTeams.0))"
        } else if teamDiffError {
            teamErrorString = "No teams found with the specified parameters. The best option found has a Euclidean difference of: \(String(format:"%g", bestOptionTeams.0))"
            
        } else {
            teams = bestOptionTeams.1
            preliminaryTeams.removeAll()
            reset()
        }
    }
    
    private func generateTeams() {
        preliminaryTeams = (1...numberOfTeams).map { Roster(name: "Team \($0)") }
        
        let selectedRoster = selectedPlayers
        var selectedMMP = selectedRoster.filter { $0.gender == .mmp }.shuffled()
        var selectedWMP = selectedRoster.filter { $0.gender == .wmp }.shuffled()
        
        let maxMMPPerTeam = calculateMaxPlayers(for: selectedMMP.count)
        let maxWMPPerTeam = calculateMaxPlayers(for: selectedWMP.count)
        
        var teamNumbers: [Int: (Int, Int)] = [:] // Tracks (MMP count, WMP count) per team
        (1...numberOfTeams).forEach { teamNumbers[$0] = (0, 0) }
        
        // Unified distribution function for MMP and WMP players
        distributePlayers(&selectedMMP, &selectedWMP, maxMMPPerTeam, maxWMPPerTeam, &teamNumbers)
    }

    // Helper function to calculate max number of players per team.
    // Must round up (ceiling): rounding to nearest can undershoot the true total
    // (e.g. 7 players / 3 teams rounds to 2/team, leaving 1 player with nowhere to
    // go and spinning distributePlayers' while loop forever), since numberOfTeams * maxPlayers
    // must always be >= totalPlayerCount for every player to find a team.
    private func calculateMaxPlayers(for totalPlayerCount: Int) -> Int {
        return Int((Double(totalPlayerCount) / Double(numberOfTeams)).rounded(.up))
    }

    private func distributePlayers(_ mmpQueue: inout [Player], _ wmpQueue: inout [Player], _ maxMMPPerTeam: Int, _ maxWMPPerTeam: Int, _ teamNumbers: inout [Int: (Int, Int)]) {
        let teamOrder = (1...numberOfTeams).shuffled() // Prevents bias in cases of unequal numbers/gender ratio
        let maxPerTeam = calculateMaxPlayers(for: mmpQueue.count + wmpQueue.count)
        while !mmpQueue.isEmpty || !wmpQueue.isEmpty {
            for teamIndex in teamOrder {
                if let (mmpCount, wmpCount) = teamNumbers[teamIndex] {
                    var totalPlayers = mmpCount + wmpCount
                    // Distribute MMP if there's room and we haven't exceeded the max
                    if !mmpQueue.isEmpty, mmpCount < maxMMPPerTeam, totalPlayers < maxPerTeam {
                        let player = mmpQueue.removeFirst()
                        preliminaryTeams[teamIndex - 1].players.append(player)
                        teamNumbers[teamIndex]?.0 = mmpCount + 1
                        totalPlayers += 1
                    }

                    // Distribute WMP similarly
                    if !wmpQueue.isEmpty, wmpCount < maxWMPPerTeam, totalPlayers < maxPerTeam {
                        let player = wmpQueue.removeFirst()
                        preliminaryTeams[teamIndex - 1].players.append(player)
                        teamNumbers[teamIndex]?.1 = wmpCount + 1
                    }
                    
                    // Stop early if queues are empty
                    if mmpQueue.isEmpty && wmpQueue.isEmpty { return }
                }
            }
        }
    }
    
    func choseBestOption(_ choseBestOption: Bool) {
        teamDiffError = false
        if choseBestOption {
            teams = bestOptionTeams.1
        }
        reset()
    }
    
    private func reset() {
        generationCount = 0
        maxRating = 0.0
        minRating = 10.0
        bestOptionTeams = (10.0, [])
    }
    
    func addPlayerViewAppear() {
        selectedPlayers.removeAll()
    }
    
    func randomize() {
        teams = []
        preliminaryTeams = []
        createTeams()
    }

    func ratingLimit() -> Double {
        if useOverall {
            return ratingVariance
        }
        return calculateRatingVariance()
    }
    
    private func calculateRatingVariance() -> Double {
        let b = [throwVariance, cutVariance, defenseVariance]
        let a = [0.0, 0.0, 0.0]
        precondition(a.count == 3 && b.count == 3)
        let dx = a[0] - b[0]
        let dy = a[1] - b[1]
        let dz = a[2] - b[2]
        return sqrt(dx*dx + dy*dy + dz*dz)
    }
    
    func gameResult(team: String, teamScore: Int, opponent: String, opponentScore: Int, context: NSManagedObjectContext) {
        guard let roster = teams.first(where: { $0.name == team }),
              let opponentRoster = teams.first(where: { $0.name == opponent }) else { return }

        let pointDiff = Double(teamScore - opponentScore)
        let allPlayers = roster.players + opponentRoster.players

        recordOLSObservation(
            pointDiff: pointDiff,
            ratingDiff: roster.averageRating - opponentRoster.averageRating,
            qualifies: true,
            crossKey: "goalCrossProduct", squaredKey: "goalSumSquaredDiffs", countKey: "goalCount"
        )
        recordOLSObservation(
            pointDiff: pointDiff,
            ratingDiff: roster.averageThrowRating - opponentRoster.averageThrowRating,
            qualifies: allPlayers.allSatisfy { $0.throwRating > 0 },
            crossKey: "throwCrossProduct", squaredKey: "throwSumSquaredDiffs", countKey: "throwCount"
        )
        recordOLSObservation(
            pointDiff: pointDiff,
            ratingDiff: roster.averageCutRating - opponentRoster.averageCutRating,
            qualifies: allPlayers.allSatisfy { $0.cutRating > 0 },
            crossKey: "cutCrossProduct", squaredKey: "cutSumSquaredDiffs", countKey: "cutCount"
        )
        recordOLSObservation(
            pointDiff: pointDiff,
            ratingDiff: roster.averageDefenseRating - opponentRoster.averageDefenseRating,
            qualifies: allPlayers.allSatisfy { $0.defenseRating > 0 },
            crossKey: "defenseCrossProduct", squaredKey: "defenseSumSquaredDiffs", countKey: "defenseCount"
        )

        applyResult(to: roster, score: teamScore, opponentScore: opponentScore, context: context)
        applyResult(to: opponentRoster, score: opponentScore, opponentScore: teamScore, context: context)

        applyRatingAdjustment(to: roster, opponent: opponentRoster, teamScore: teamScore, opponentScore: opponentScore, context: context)
        applyRatingAdjustment(to: opponentRoster, opponent: roster, teamScore: opponentScore, opponentScore: teamScore, context: context)
    }

    func applyRatingAdjustment(to roster: Roster, opponent: Roster, teamScore: Int, opponentScore: Int, context: NSManagedObjectContext?) {
        guard autoAdjustRatings, pointsPerRatingUnit > 0 else { return }
        let pointDiff = Double(teamScore - opponentScore)
        let ratingDiff = roster.averageRating - opponent.averageRating
        let expected = ratingDiff * pointsPerRatingUnit
        let deviation = pointDiff - expected
        guard deviation != 0 else { return }

        let totalAdjustment = adjustmentStrength * deviation / pointsPerRatingUnit
        let p = Double(adjustmentCurve)
        let boundary = totalAdjustment >= 0 ? Self.maxRatingBound : Self.minRatingBound

        let weights = roster.players.map { player -> Double in
            pow(max(0, abs(boundary - player.overallRating)), p)
        }
        let sumWeights = weights.reduce(0, +)
        guard sumWeights > 0 else { return }

        for (index, player) in roster.players.enumerated() {
            let share = totalAdjustment * weights[index] / sumWeights
            let newRating = min(Self.maxRatingBound, max(Self.minRatingBound, player.overallRating + share))
            guard newRating != player.overallRating else { continue }
            player.overallRating = newRating
            if let context {
                player.updatePlayer([.overallRating(newRating)], context: context)
            }
        }
    }

    private func recordOLSObservation(pointDiff: Double, ratingDiff: Double, qualifies: Bool, crossKey: String, squaredKey: String, countKey: String) {
        guard qualifies, ratingDiff != 0 else { return }
        let ud = UserDefaults.standard
        ud.set(ud.double(forKey: crossKey) + ratingDiff * pointDiff, forKey: crossKey)
        ud.set(ud.double(forKey: squaredKey) + ratingDiff * ratingDiff, forKey: squaredKey)
        ud.set(ud.integer(forKey: countKey) + 1, forKey: countKey)
    }

    private func applyResult(to roster: Roster, score: Int, opponentScore: Int, context: NSManagedObjectContext) {
        let diff = score - opponentScore
        for player in roster.players {
            player.pointDifferential += diff
            if diff > 0 {
                player.wins += 1
                player.updatePlayer([.wins(player.wins), .pointDifferential(player.pointDifferential)], context: context)
            } else if diff < 0 {
                player.losses += 1
                player.updatePlayer([.losses(player.losses), .pointDifferential(player.pointDifferential)], context: context)
            } else {
                player.ties += 1
                player.updatePlayer([.ties(player.ties), .pointDifferential(player.pointDifferential)], context: context)
            }
        }
    }
    
    // MARK: - Persistence for Teams
    private func saveCurrentTeams() {
        CoreDataStack.shared.replaceSavedTeams(with: teams)
    }

    func loadSavedTeams() {
        // Only restore on first load; otherwise returning to this view would discard in-memory teams.
        guard teams.isEmpty else { return }
        let saved = CoreDataStack.shared.fetchRosters()
        guard !saved.isEmpty else { return }
        isLoadingSavedTeams = true
        teams = saved
        isLoadingSavedTeams = false
    }

    // MARK: - Manual Team Editing
    func movePlayer(withID idString: String, to destination: Roster) {
        guard let source = teams.first(where: { $0.players.contains(where: { $0.idString == idString }) }),
              source !== destination,
              let index = source.players.firstIndex(where: { $0.idString == idString }) else { return }
        let player = source.players.remove(at: index)
        destination.players.append(player)
        // Moving a player mutates rosters in place (not the `teams` array), so save explicitly.
        saveCurrentTeams()
    }

}
