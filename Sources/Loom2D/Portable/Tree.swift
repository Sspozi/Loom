import Foundation

struct P2TreeNode {
    var box: P2AABB
    var parent: Int32
    var child1: Int32
    var child2: Int32
    var height: Int32
    var data: Int32
    var enlarged = false
    @inline(__always) var isLeaf: Bool { child1 == -1 }
}

struct P2Tree {
    var nodes = P2Buffer<P2TreeNode>(capacity: 64)
    var root: Int32 = -1
    var freeList: Int32 = -1
    var stack = P2Buffer<Int32>(capacity: 64)
    var units = P2Buffer<Int32>(capacity: 16)
    var leafCount = 0

    func free() { nodes.free(); stack.free(); units.free() }

    private mutating func allocate() -> Int32 {
        if freeList != -1 {
            let i = freeList
            freeList = nodes[i].parent
            return i
        }
        nodes.append(P2TreeNode(box: P2AABB(lower: .zero, upper: .zero), parent: -1, child1: -1, child2: -1, height: 0, data: -1))
        return Int32(nodes.count - 1)
    }

    private mutating func release(_ i: Int32) {
        nodes[i].parent = freeList
        nodes[i].height = -1
        nodes[i].child1 = -1
        freeList = i
    }

    mutating func insert(_ box: P2AABB, data: Int32) -> Int32 {
        let leaf = allocate()
        nodes[leaf] = P2TreeNode(box: box, parent: -1, child1: -1, child2: -1, height: 0, data: data)
        insertLeaf(leaf)
        leafCount += 1
        return leaf
    }

    mutating func remove(_ leaf: Int32) {
        removeLeaf(leaf)
        release(leaf)
        leafCount -= 1
    }

    mutating func move(_ leaf: Int32, _ box: P2AABB) {
        removeLeaf(leaf)
        nodes[leaf].box = box
        insertLeaf(leaf)
    }

    mutating func enlarge(_ leaf: Int32, _ box: P2AABB) {
        nodes[leaf].box = box
        var p = nodes[leaf].parent
        while p != -1 {
            let grown = !nodes[p].box.contains(box)
            if grown { nodes[p].box = nodes[p].box.union(box) } else if nodes[p].enlarged { break }
            nodes[p].enlarged = true
            p = nodes[p].parent
        }
    }

    mutating func rebuild() {
        guard root != -1, nodes[root].enlarged else { return }
        units.removeAll()
        stack.removeAll()
        stack.append(root)
        while stack.count > 0 {
            let i = stack[stack.count - 1]
            stack.removeLast()
            if nodes[i].isLeaf || !nodes[i].enlarged {
                units.append(i)
                continue
            }
            stack.append(nodes[i].child1)
            stack.append(nodes[i].child2)
            release(i)
        }
        root = build(0, units.count, -1)
    }

    private mutating func build(_ lo: Int, _ hi: Int, _ parent: Int32) -> Int32 {
        let u = units
        if hi - lo == 1 {
            nodes[u[lo]].parent = parent
            return u[lo]
        }
        var cMin = nodes[u[lo]].box.lower + nodes[u[lo]].box.upper, cMax = cMin
        for k in (lo + 1)..<hi {
            let c = nodes[u[k]].box.lower + nodes[u[k]].box.upper
            cMin = vmin(cMin, c)
            cMax = vmax(cMax, c)
        }
        let axis = cMax.x - cMin.x >= cMax.y - cMin.y ? 0 : 1
        let split = (cMin[axis] + cMax[axis]) * 0.5
        var i = lo, j = hi - 1
        while i <= j {
            let b = nodes[u[i]].box
            if (b.lower + b.upper)[axis] < split {
                i += 1
            } else {
                let t = u[i]
                u[i] = u[j]
                u[j] = t
                j -= 1
            }
        }
        let n = hi - lo
        let least = max(1, n / 8)
        let mid = (i - lo < least || hi - i < least) ? lo + n / 2 : i
        let node = allocate()
        let c1 = build(lo, mid, node)
        let c2 = build(mid, hi, node)
        nodes[node] = P2TreeNode(box: nodes[c1].box.union(nodes[c2].box), parent: parent, child1: c1, child2: c2, height: 1 + max(nodes[c1].height, nodes[c2].height), data: -1)
        return node
    }

    private mutating func insertLeaf(_ leaf: Int32) {
        if root == -1 {
            root = leaf
            nodes[leaf].parent = -1
            return
        }
        let leafBox = nodes[leaf].box
        var index = root
        while !nodes[index].isLeaf {
            let c1 = nodes[index].child1, c2 = nodes[index].child2
            let area = nodes[index].box.perimeter
            let combined = nodes[index].box.union(leafBox).perimeter
            let cost = 2 * combined
            let inheritance = 2 * (combined - area)
            let u1 = leafBox.union(nodes[c1].box).perimeter
            let cost1 = (nodes[c1].isLeaf ? u1 : u1 - nodes[c1].box.perimeter) + inheritance
            let u2 = leafBox.union(nodes[c2].box).perimeter
            let cost2 = (nodes[c2].isLeaf ? u2 : u2 - nodes[c2].box.perimeter) + inheritance
            if cost < cost1 && cost < cost2 { break }
            index = cost1 < cost2 ? c1 : c2
        }
        let sibling = index
        let oldParent = nodes[sibling].parent
        let newParent = allocate()
        nodes[newParent] = P2TreeNode(box: leafBox.union(nodes[sibling].box), parent: oldParent, child1: sibling, child2: leaf, height: nodes[sibling].height + 1, data: -1)
        if oldParent != -1 {
            if nodes[oldParent].child1 == sibling { nodes[oldParent].child1 = newParent } else { nodes[oldParent].child2 = newParent }
        } else {
            root = newParent
        }
        nodes[sibling].parent = newParent
        nodes[leaf].parent = newParent
        index = nodes[leaf].parent
        while index != -1 {
            index = balance(index)
            let c1 = nodes[index].child1, c2 = nodes[index].child2
            nodes[index].height = 1 + max(nodes[c1].height, nodes[c2].height)
            nodes[index].box = nodes[c1].box.union(nodes[c2].box)
            index = nodes[index].parent
        }
    }

    private mutating func removeLeaf(_ leaf: Int32) {
        if leaf == root {
            root = -1
            return
        }
        let parent = nodes[leaf].parent
        let grand = nodes[parent].parent
        let sibling = nodes[parent].child1 == leaf ? nodes[parent].child2 : nodes[parent].child1
        if grand != -1 {
            if nodes[grand].child1 == parent { nodes[grand].child1 = sibling } else { nodes[grand].child2 = sibling }
            nodes[sibling].parent = grand
            release(parent)
            var index = grand
            while index != -1 {
                index = balance(index)
                let c1 = nodes[index].child1, c2 = nodes[index].child2
                nodes[index].box = nodes[c1].box.union(nodes[c2].box)
                nodes[index].height = 1 + max(nodes[c1].height, nodes[c2].height)
                index = nodes[index].parent
            }
        } else {
            root = sibling
            nodes[sibling].parent = -1
            release(parent)
        }
    }

    private mutating func replaceChild(_ parent: Int32, _ old: Int32, _ new: Int32) {
        if parent != -1 {
            if nodes[parent].child1 == old { nodes[parent].child1 = new } else { nodes[parent].child2 = new }
        } else {
            root = new
        }
    }

    private mutating func balance(_ iA: Int32) -> Int32 {
        if nodes[iA].isLeaf || nodes[iA].height < 2 { return iA }
        let iB = nodes[iA].child1, iC = nodes[iA].child2
        let bal = nodes[iC].height - nodes[iB].height
        if bal > 1 {
            let iF = nodes[iC].child1, iG = nodes[iC].child2
            nodes[iC].child1 = iA
            nodes[iC].parent = nodes[iA].parent
            nodes[iA].parent = iC
            replaceChild(nodes[iC].parent, iA, iC)
            if nodes[iF].height > nodes[iG].height {
                nodes[iC].child2 = iF
                nodes[iA].child2 = iG
                nodes[iG].parent = iA
                nodes[iA].box = nodes[iB].box.union(nodes[iG].box)
                nodes[iC].box = nodes[iA].box.union(nodes[iF].box)
                nodes[iA].height = 1 + max(nodes[iB].height, nodes[iG].height)
                nodes[iC].height = 1 + max(nodes[iA].height, nodes[iF].height)
            } else {
                nodes[iC].child2 = iG
                nodes[iA].child2 = iF
                nodes[iF].parent = iA
                nodes[iA].box = nodes[iB].box.union(nodes[iF].box)
                nodes[iC].box = nodes[iA].box.union(nodes[iG].box)
                nodes[iA].height = 1 + max(nodes[iB].height, nodes[iF].height)
                nodes[iC].height = 1 + max(nodes[iA].height, nodes[iG].height)
            }
            return iC
        }
        if bal < -1 {
            let iD = nodes[iB].child1, iE = nodes[iB].child2
            nodes[iB].child1 = iA
            nodes[iB].parent = nodes[iA].parent
            nodes[iA].parent = iB
            replaceChild(nodes[iB].parent, iA, iB)
            if nodes[iD].height > nodes[iE].height {
                nodes[iB].child2 = iD
                nodes[iA].child1 = iE
                nodes[iE].parent = iA
                nodes[iA].box = nodes[iC].box.union(nodes[iE].box)
                nodes[iB].box = nodes[iA].box.union(nodes[iD].box)
                nodes[iA].height = 1 + max(nodes[iC].height, nodes[iE].height)
                nodes[iB].height = 1 + max(nodes[iA].height, nodes[iD].height)
            } else {
                nodes[iB].child2 = iE
                nodes[iA].child1 = iD
                nodes[iD].parent = iA
                nodes[iA].box = nodes[iC].box.union(nodes[iD].box)
                nodes[iB].box = nodes[iA].box.union(nodes[iE].box)
                nodes[iA].height = 1 + max(nodes[iC].height, nodes[iD].height)
                nodes[iB].height = 1 + max(nodes[iA].height, nodes[iE].height)
            }
            return iB
        }
        return iA
    }

    @inline(__always) func visit(_ box: P2AABB, _ body: (Int32) -> Void) {
        var stack = [Int32](repeating: 0, count: 256)
        visit(box, stack: &stack, body)
    }

    @inline(__always) func visit(_ box: P2AABB, stack: inout [Int32], _ body: (Int32) -> Void) {
        guard root != -1 else { return }
        var top = 1
        stack[0] = root
        let nodes = self.nodes
        while top > 0 {
            top -= 1
            let i = Int(stack[top])
            guard nodes[i].box.overlaps(box) else { continue }
            if nodes[i].child1 == -1 {
                body(nodes[i].data)
            } else if top + 2 <= 256 {
                stack[top] = nodes[i].child1
                stack[top + 1] = nodes[i].child2
                top += 2
            }
        }
    }

    mutating func query(_ box: P2AABB, into out: inout P2Buffer<Int32>) {
        guard root != -1 else { return }
        stack.removeAll()
        stack.append(root)
        while stack.count > 0 {
            let i = stack[stack.count - 1]
            stack.removeLast()
            let n = nodes[i]
            guard n.box.overlaps(box) else { continue }
            if n.isLeaf {
                out.append(n.data)
            } else {
                stack.append(n.child1)
                stack.append(n.child2)
            }
        }
    }

    mutating func rayCast(from p1: V2, to p2: V2, maxFraction: Float, _ visit: (Int32, Float) -> Float) {
        guard root != -1 else { return }
        let r = normalize(p2 - p1)
        let v = leftPerp(r)
        let absV = V2(Swift.abs(v.x), Swift.abs(v.y))
        var maxF = maxFraction
        var segEnd = p1 + maxF * (p2 - p1)
        var segBox = P2AABB(lower: vmin(p1, segEnd), upper: vmax(p1, segEnd))
        stack.removeAll()
        stack.append(root)
        while stack.count > 0 {
            let i = stack[stack.count - 1]
            stack.removeLast()
            let n = nodes[i]
            guard n.box.overlaps(segBox) else { continue }
            let c = (n.box.lower + n.box.upper) * 0.5
            let h = (n.box.upper - n.box.lower) * 0.5
            if Swift.abs(dot(v, p1 - c)) - dot(absV, h) > 0 { continue }
            if n.isLeaf {
                let f = visit(n.data, maxF)
                if f == 0 { return }
                if f > 0 && f < maxF {
                    maxF = f
                    segEnd = p1 + maxF * (p2 - p1)
                    segBox = P2AABB(lower: vmin(p1, segEnd), upper: vmax(p1, segEnd))
                }
            } else {
                stack.append(n.child1)
                stack.append(n.child2)
            }
        }
    }
}
