//
//  TypingSignposts.swift
//  AkkharaKit
//
//  Intervals on the typing path for Instruments: record the keyboard with
//  the Time Profiler (or os_signpost) template and read them under Points
//  of Interest. They cost next to nothing when nothing records.
//

import os

let typingSignposter = OSSignposter(subsystem: "com.forcefidele.akkhara-keyboard", category: .pointsOfInterest)
