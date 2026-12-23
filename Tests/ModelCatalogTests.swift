import XCTest
@testable import IysCodeMovilCore

@MainActor
final class ModelCatalogTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() async throws {
        suiteName = "models-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
    }

    // MARK: The provider's list

    func testReadsTheListShapesServersUse() {
        func ids(_ json: String) -> [String] { RemoteModelProvider.modelIDs(from: Data(json.utf8)) }
        XCTAssertEqual(ids(#"{"object":"list","data":[{"id":"qwen/qwen4-35b-a3b"},{"id":"z-ai/glm-5.3-flash"}]}"#),
                       ["qwen/qwen4-35b-a3b", "z-ai/glm-5.3-flash"])
        XCTAssertEqual(ids(#"{"models":[{"name":"llama3.2:latest"}]}"#), ["llama3.2:latest"])
        XCTAssertEqual(ids(#"[{"id":"a"},{"id":""}]"#), ["a"])
        XCTAssertEqual(ids("<html>"), [])
    }

    func testNvidiaShowsModelsPublishedToday() throws {
        let nvidia = try XCTUnwrap(SandboxModelProvider.provider(id: "nvidia"))
        let models = SandboxModelCatalog.orderedModelIDs(
            available: ["qwen/qwen4-35b-a3b", nvidia.fallbackModel], preferred: nvidia.preferredModels, fallback: nvidia.fallbackModel)
        XCTAssertEqual(models, [nvidia.fallbackModel, "qwen/qwen4-35b-a3b"])
    }

    func testAConversationNeverStartsOnAModelThatCantChat() {
        let models = ["nvidia/nv-embed-v1", "qwen/qwen4-35b-a3b"]
        XCTAssertEqual(SandboxModelCatalog.startingModel(in: models, saved: nil, fallback: ""), "qwen/qwen4-35b-a3b")
        XCTAssertEqual(SandboxModelCatalog.startingModel(in: models, saved: "nvidia/nv-embed-v1", fallback: ""), "nvidia/nv-embed-v1")
        XCTAssertNil(SandboxModelCatalog.startingModel(in: [], saved: "x", fallback: ""))
    }

    func testSetsApartWhatCantHoldAConversation() {
        for id in ["nvidia/nemotron-3.5-embed-8b", "nvidia/llama-3.1-nemotron-safety-guard-8b-v3", "nvidia/nvclip",
                   "fastino/gliner2-pii", "nvidia/riva-translate-4b-instruct-v2", "gpt-image-1", "whisper-1"] {
            XCTAssertFalse(ModelKind.canChat(id), id)
        }
        for id in ["nvidia/nemotron-3-ultra-550b-a55b", "qwen/qwen4-35b-a3b", "moonshotai/kimi-k3.1-pro", "z-ai/glm-5.3-flash",
                   "nvidia/nemotron-3.5-super-vl-120b-a12b", "google/gemma-3-12b-it", "gpt-4o-mini"] {
            XCTAssertTrue(ModelKind.canChat(id), id)
        }
    }

    // MARK: Testing and removing

    func testKeepsResultsAndRemovalsBetweenLaunches() async {
        let catalog = ModelCatalog(defaults: defaults)
        await catalog.test(["bueno", "malo"], route: "nvidia") { id in
            .checked(id == "bueno" ? .ok : .failed("No está disponible para tu cuenta"))
        }
        catalog.remove(route: "nvidia", model: "malo")

        let reopened = ModelCatalog(defaults: defaults)
        XCTAssertEqual(reopened.check(route: "nvidia", model: "bueno"), .ok)
        XCTAssertEqual(reopened.check(route: "nvidia", model: "malo")?.answers, false)
        XCTAssertTrue(reopened.isRemoved(route: "nvidia", model: "malo"))
        XCTAssertFalse(reopened.isRemoved(route: "openai", model: "malo"))
        reopened.restore(route: "nvidia", model: "malo")
        XCTAssertFalse(ModelCatalog(defaults: defaults).isRemoved(route: "nvidia", model: "malo"))
    }

    func testARateLimitStopsTheRoundAndBlamesNoModel() async {
        let catalog = ModelCatalog(defaults: defaults)
        let asked = Counter()
        await catalog.test(["a", "b", "c", "d"], route: "nvidia", atOnce: 1) { id in
            await asked.add()
            return id == "a" ? .checked(.ok) : .inconclusive("Pausa")
        }
        let total = await asked.value
        XCTAssertEqual(total, 2)
        XCTAssertEqual(catalog.notice, "Pausa")
        XCTAssertNil(catalog.check(route: "nvidia", model: "b"))
        XCTAssertTrue(catalog.testing.isEmpty)
    }

    func testForgetOnlyClearsThatProvider() {
        let catalog = ModelCatalog(defaults: defaults)
        catalog.record(.ok, route: "custom-1", model: "x")
        catalog.record(.ok, route: "custom-12", model: "x")
        catalog.forget(route: "custom-1")
        XCTAssertNil(catalog.check(route: "custom-1", model: "x"))
        XCTAssertEqual(catalog.check(route: "custom-12", model: "x"), .ok)
    }

    func testExplainsWhyAModelFailed() {
        XCTAssertEqual(RemoteModelProvider.probeResult(for: ModelProviderError.invalidRequest("HTTP 404: Function not found")),
                       .checked(.failed("No está disponible para tu cuenta")))
        // A busy model isn't a broken one: it must not end up in "Quitar los que no sirven".
        XCTAssertEqual(RemoteModelProvider.probeResult(for: URLError(.timedOut)), .checked(.slow))
        XCTAssertFalse(ModelCheck.slow.isBroken)
        if case .checked = RemoteModelProvider.probeResult(for: ModelProviderError.rateLimited(retryAfter: 5)) {
            XCTFail("Un límite no dice nada del modelo")
        }
        if case .checked = RemoteModelProvider.probeResult(for: URLError(.notConnectedToInternet)) {
            XCTFail("Sin internet no se puede juzgar un modelo")
        }
    }

    // MARK: Custom provider

    func testCleansUpTheAddressPeoplePaste() throws {
        XCTAssertEqual(try CustomModelProvider.normalizedBaseURL(" https://api.ejemplo.com/v1/ "), "https://api.ejemplo.com/v1")
        XCTAssertEqual(try CustomModelProvider.normalizedBaseURL("api.ejemplo.com/v1/chat/completions"), "https://api.ejemplo.com/v1")
        XCTAssertEqual(try CustomModelProvider.normalizedBaseURL("192.168.1.20:11434/v1"), "http://192.168.1.20:11434/v1")
        XCTAssertEqual(try CustomModelProvider.normalizedBaseURL("http://100.101.102.103:8000/v1/models"), "http://100.101.102.103:8000/v1")
    }

    func testNeverSendsAKeyInTheClearOutsideThePersonsNetwork() {
        for address in ["http://api.ejemplo.com/v1", "http://172.32.0.1/v1", "http://100.128.0.1/v1", "http://10.0.0.1.ejemplo.com/v1"] {
            XCTAssertThrowsError(try CustomModelProvider.normalizedBaseURL(address), address) {
                XCTAssertEqual($0 as? CustomModelProvider.AddressError, .unprotected)
            }
        }
        for address in ["", "ftp://x.com", "https://user:clave@x.com/v1", "https://x.com/v1?key=1"] {
            XCTAssertThrowsError(try CustomModelProvider.normalizedBaseURL(address), address)
        }
    }

    func testSavesEditsAndDeletesCustomProvidersWithoutTheirKey() throws {
        var provider = CustomModelProvider(name: "Mi servidor", baseURL: "https://api.ejemplo.com/v1", model: "mio-1")
        CustomModelProvider.save(provider, defaults: defaults)
        provider.name = "Otro nombre"
        CustomModelProvider.save(provider, defaults: defaults)
        XCTAssertEqual(CustomModelProvider.load(defaults: defaults), [provider])

        let option = provider.provider
        XCTAssertTrue(option.isCustom)
        XCTAssertEqual(option.fallbackModel, "mio-1")
        XCTAssertNil(option.apiKeyURL)

        CustomModelProvider.delete(id: provider.id, defaults: defaults)
        XCTAssertEqual(CustomModelProvider.load(defaults: defaults), [])
    }

    // MARK: Names

    func testNamesReadLikeNames() {
        XCTAssertEqual(ModelDisplayName.friendly("nvidia/nemotron-3-ultra-550b-a55b"), "Nemotron 3 Ultra 550B")
        XCTAssertEqual(ModelDisplayName.friendly("z-ai/glm-5.3-flash"), "GLM-5.3 Flash")
        XCTAssertEqual(ModelDisplayName.friendly("gpt-6-astra"), "GPT-6 Astra")
        XCTAssertEqual(ModelDisplayName.friendly("minimaxai/minimax-m3.1-flash"), "MiniMax M3.1 Flash")
        XCTAssertEqual(ModelDisplayName.friendly("qwen/qwen4-35b-a3b:free"), "Qwen4 35B (free)")
        XCTAssertEqual(ModelDisplayName.friendly("nvidia/nemotron-3.5-bolt-e4b"), "Nemotron 3.5 Bolt E4B")
        XCTAssertEqual(ModelDisplayName.friendly("Grok en tu computadora"), "Grok en tu computadora")
        XCTAssertEqual(ModelDisplayName.short("nvidia/nemotron-3-ultra-550b-a55b"), "Nemotron 3 Ultra")
        XCTAssertEqual(ModelDisplayName.short("google/gemma-3-12b-it"), "Gemma 3 12B")
        XCTAssertNil(ModelDisplayName.short(" "))
    }
}

private actor Counter {
    private(set) var value = 0
    func add() { value += 1 }
}
