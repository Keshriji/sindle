// ConstellationNode.swift — Polaris
// Data types for the network. One node per lyric word; edges join each node to earlier ones.
import CoreGraphics

/// A word's fixed place in the (unit-space) network layout.
struct ConstellationNode {
    let index: Int                 // word index in the song
    let group: Int                 // which network (phrase) it belongs to
    let local: Int                 // position within that network
    let layout: CGPoint            // unit space: x ≈ 0…1.1, y 0…1
    let parents: [Int]             // earlier word indices this node connects to (first = the previous word)
    let labelSide: Int             // 0 right-below, 1 left-below, 2 above, 3 below
    let bigPlacement: Int          // where the large active word sits: 0 below, 1 beside, 2 above
}

struct ConstellationEdge {
    let from: Int
    let to: Int
}

/// What the renderer draws for one node this frame.
struct ConstellationDrawNode {
    let index: Int
    var position: CGPoint
    var alpha: CGFloat             // appearance × network fade
    var activeness: CGFloat        // 1 = being sung
    var ring: CGFloat              // 0…1 strength of the target ring (a faint ghost ring on the next word)
    var offset: CGFloat            // word index − progress
}

struct ConstellationDrawEdge {
    var a: CGPoint
    var b: CGPoint
    var alpha: CGFloat
    var selected: Bool             // touches the word being sung
}

/// A lyric word, small beside its node or large when it is the one being sung.
struct LyricNodeLabel {
    let index: Int
    let text: String
    var center: CGPoint
    var em: CGFloat
    var opacity: CGFloat
    var activeness: CGFloat
}

struct ConstellationFrame {
    var nodes: [ConstellationDrawNode] = []
    var edges: [ConstellationDrawEdge] = []
    var labels: [LyricNodeLabel] = []
}
