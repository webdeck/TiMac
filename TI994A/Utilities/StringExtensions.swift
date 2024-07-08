//
//  StringExtensions.swift
//  TI994A
//
//  Created by Mike Riccio on 7/8/24.
//

import Foundation


public extension String {
    func leftPad(toLength: Int) -> String {
        if (count < toLength) {
            return "".padding(toLength: toLength - count, withPad: " ", startingAt: 0) + self
        } else {
            return self
        }
    }
}
