// Compiled to web/drift_worker.js by tool/web/build_web.sh. Runs SQLite for the
// web build in a worker, so database work stays off the UI thread.
import 'package:drift/wasm.dart';

void main() => WasmDatabase.workerMainForOpen();
