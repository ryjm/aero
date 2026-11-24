import AeroKit
import Foundation
import os

extension SeerClient {
    func rwkvHead() async throws -> Int64? {
        struct Snapshot: Decodable { let head: Int64? }
        let response = try await access.request(.get, path: ShipPath("/~/scry/seer/rwkv.json"))
        guard (200..<300).contains(response.status) else { throw AeroError.http(status: response.status, body: "") }
        return try JSONDecoder().decode(Snapshot.self, from: response.body).head
    }
}

/// One hidden page per review visit. A render during a pass requests one more pass against the latest config.
@MainActor
final class SeerRwkvRunner {
    private let webPage: NativeWebPage
    private let isPresented: @MainActor () -> Bool
    private var worker: Task<Void, Never>?
    private var requested = false
    private var page: (any NativePageSession)?

    private static let shell = """
    <!doctype html><html><head><meta charset="utf-8">
    <script>window.module = {exports: {}};</script>
    <script src="/apps/seer/rwkv-loader.js"></script></head><body></body></html>
    """

    // The page and worker both load the original script. Only its injected fetch has a native handoff;
    // a captured form is not a successful HTTP response. ShipAccess owns delivery and confirmation.
    private static let capture = """
    const {run, workerEngine} = window.module?.exports ?? {};
    if (typeof run !== 'function' || typeof workerEngine !== 'function') return false;
    let form = null;
    await run({
        base: document.baseURI,
        engine: workerEngine(() => new Worker('/apps/seer/rwkv-loader.js')),
        fetch: (url, options) => {
            if (typeof url === 'string' && (!options?.method || options.method === 'GET')) {
                return window.fetch(url, options);
            }
            if (url === '/apps/seer/actions/rwkv-predictions' && options?.method === 'POST' &&
                options.credentials === 'same-origin' &&
                options.headers?.['content-type'] === 'application/x-www-form-urlencoded' &&
                typeof options.body === 'string') {
                form = form === null ? options.body : true;
                throw new Error('Prediction form handed to Aero for delivery');
            }
            form = true;
            throw new Error('Unexpected RWKV request');
        }
    });
    return form;
    """

    init(webPage: NativeWebPage, isPresented: @escaping @MainActor () -> Bool) {
        self.webPage = webPage
        self.isPresented = isPresented
    }

    func request(in store: SeerStore) {
        requested = true
        guard worker == nil else { return }
        worker = Task {
            defer { worker = nil }
            while requested, current(in: store) {
                requested = false
                await predict(in: store)
            }
        }
    }

    func stop() {
        requested = false
        worker?.cancel()
        page?.close()
        page = nil
    }

    private func current(in store: SeerStore) -> Bool {
        !Task.isCancelled && isPresented() && store.libraryWritesInScope && webPage.isCurrent()
    }

    private func predict(in store: SeerStore) async {
        // The loader decides whether this render needs inference.
        guard let active = await prepared(in: store), current(in: store) else { return }
        let result: Any?
        do {
            result = try await active.evaluate(Self.capture)
        } catch {
            active.close()
            if page === active { page = nil }
            return
        }
        guard current(in: store), page === active else { return }
        if let invalidRequest = result as? Bool {
            if invalidRequest {
                Logger().error("RWKV loader returned an invalid prediction request")
            } else {
                Logger().error("RWKV loader exports unavailable")
            }
            return
        }
        guard let form = result as? String else { return }
        guard let batch = try? SeerPredictionBatch(rwkvForm: form) else {
            Logger().error("RWKV loader returned an invalid prediction form")
            return
        }
        guard let head = try? await store.client.rwkvHead(), head == batch.head,
              current(in: store), page === active else { return }
        if let delivery = store.submitPredictions(batch) { await delivery.value }
    }

    private func prepared(in store: SeerStore) async -> (any NativePageSession)? {
        if let page { return page }
        guard let section = try? Term("review"), let active = await webPage.makePage() else { return nil }
        guard current(in: store) else { active.close(); return nil }
        page = active
        guard await active.load(Self.shell, section: section), current(in: store), page === active else {
            active.close()
            if page === active { page = nil }
            return nil
        }
        return active
    }
}
