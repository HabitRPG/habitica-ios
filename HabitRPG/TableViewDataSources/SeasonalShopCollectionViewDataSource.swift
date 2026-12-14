//
//  SeasonalShopCollectionViewDataSource.swift
//  Habitica
//
//  Created by Phillip Thelen on 10.03.23.
//  Copyright © 2023 HabitRPG Inc. All rights reserved.
//

import Foundation
import Habitica_Models

class SeasonalShopCollectionViewDataSource: ShopCollectionViewDataSource {
    
    override func loadCategories(_ categories: [ShopCategoryProtocol]) {
        sections.removeAll()
        for category in categories {
            let newSection = ItemSection<InAppRewardProtocol>(key: category.identifier, title: category.text)
            newSection.items = category.items
            newSection.endDates = category.endDates
            sections.append(newSection)
        }
        moveClassGearToTop()
        collectionView?.reloadData()
    }
    
    // Gold before gems. Gold: own class gear > other class gear > rest (transformation items).
    // Gems: quests > own class gear > other classes in chunks. Newest release first within a group.
    override func moveClassGearToTop() {
        let classOrder = ["rogue", "warrior", "wizard", "healer"]
        let sortKey = { (section: ItemSection<InAppRewardProtocol>) -> (Int, Int, Int) in
            let currencyRank = section.items.first?.currency == "gold" ? 0 : 1
            if section.key == "quests" {
                return (currencyRank, 0, 0)
            }
            let gearClass = section.items.first { $0.isValid }?.actualClass
            let groupRank: Int
            if let gearClass = gearClass, gearClass == self.userClass {
                groupRank = 1
            } else if let gearClass = gearClass, let index = classOrder.firstIndex(of: gearClass) {
                groupRank = 2 + index
            } else {
                groupRank = 10
            }
            return (currencyRank, groupRank, -self.findReleaseYear(key: section.items.first?.key ?? ""))
        }
        sections.sort { sortKey($0) < sortKey($1) }
    }

    private func findReleaseYear(key: String) -> Int {
        let result = key.filter({ $0.isNumber })
        if result.isEmpty {
            return 2014
        } else {
            return Int(result) ?? 0
        }
    }
}
