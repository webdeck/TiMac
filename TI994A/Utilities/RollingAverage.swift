//
//  RollingAverage.swift
//  TI994A
//
//  Created by Mike Riccio on 2/22/24.
//

import Foundation


class RollingAverage {
    private var values: [Int]
    private var index: Int = 0

    private(set) var windowSize: Int
    private(set) var total: Int = 0
    private(set) var count: Int = 0
    
    init(windowSize: Int) {
        values = [Int](repeating: 0, count: windowSize)
        self.windowSize = windowSize
    }
    
    func addValue(_ value: Int) {
        let oldValue = values[index]
        values[index] = value
        total += value - oldValue
        index = (index + 1) % windowSize
        if (count < windowSize) {
            count += 1
        }
    }
    
    func getAverage() -> Double {
        if (count > 0) {
            return Double(total) / Double(count)
        } else {
            return Double(0)
        }
    }
}
