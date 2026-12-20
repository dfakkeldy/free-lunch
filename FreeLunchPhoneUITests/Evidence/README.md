# Largest-text scale regression evidence

The screenshot (`scale-session-old-helper-timeout.png`) shows the Logged sheet
after a tap intended for `plate.scale.startCumulative`. At the largest Dynamic
Type size, the partially covered row can report hittable while the synthesized
tap hits the fixed Log bar. Commit `ab2eb43` scrolls the row above that bar and
reveals End; `ScaleSessionUITests` asserts that the accidental Log action did
not fire (`postLog.done` does not exist) and checks End's hittability. No
production layout change was needed.
