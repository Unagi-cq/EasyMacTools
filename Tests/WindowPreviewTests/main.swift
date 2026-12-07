import Foundation

func target(_ index: UInt32) -> WindowPreviewQueue.Target {
    WindowPreviewQueue.Target(id: "test:\(index)", windowID: index)
}

var queue = WindowPreviewQueue()
let firstWindow = target(1)
let secondWindow = target(2)
let selectedBeyondThumbnails = target(25)

queue.reset(targets: [firstWindow])
let timedOut = queue.next()!
precondition(queue.finish(timedOut, at: 2))
precondition(!queue.finish(timedOut, at: 2.1), "A late image must not override a timeout even when the queue is empty")
precondition(queue.next() == nil)
queue.reset(targets: [firstWindow])
let restarted = queue.next()!
precondition(!queue.finish(timedOut, at: 3), "A previous session cannot complete the same window in a new session")
precondition(queue.finish(restarted, at: 3))
print("PASS: timed-out, late, and previous-session frame callbacks are accepted at most once")

queue.reset(targets: [firstWindow, secondWindow])
queue.prioritize(firstWindow, at: 10)
queue.prioritize(secondWindow, at: 10.1)
queue.prioritize(selectedBeyondThumbnails, at: 10.2)
let selected = queue.next()!
precondition(selected.target == selectedBeyondThumbnails, "Use the current selection even before window discovery completes")
queue.prioritize(selectedBeyondThumbnails, at: 11.1)
precondition(queue.next() == nil)
precondition(queue.finish(selected, at: 11.2))
let firstThumbnail = queue.next()!
precondition(firstThumbnail.target == firstWindow, "Repeated selection during capture must not delay pending thumbnails")
precondition(queue.finish(firstThumbnail, at: 11.6))
queue.prioritize(selectedBeyondThumbnails, at: 11.65)
let secondThumbnail = queue.next()!
precondition(secondThumbnail.target == secondWindow)
precondition(queue.finish(secondThumbnail, at: 11.7))
queue.prioritize(selectedBeyondThumbnails, at: 12.1)
let refresh = queue.next()!
precondition(refresh.target == selectedBeyondThumbnails, "The selected window refreshes after its capture cooldown")
precondition(queue.finish(refresh, at: 12.2))
queue.reset()
precondition(queue.next() == nil)
print("PASS: current selection captures first, in-flight refreshes are deduplicated, and thumbnails drain in order")
