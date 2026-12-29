import SwiftUI
import Sentry

@main
struct HangTenApp: App {
    @Environment(\.scenePhase) private var scenePhase
    #if DEBUG
    // Hosted unit tests load their bundle in this process. UI tests run in a
    // separate runner, so they must still launch the full application UI.
    static var isUnitTestHost: Bool {
        ProcessInfo.processInfo.environment["XCTestBundlePath"]?
            .hasSuffix("/HangTenTests.xctest") == true
    }
    #endif

	@StateObject private var motherboardBluetoothService: MotherboardBluetoothService
	@StateObject private var motherboardSettingsStore: MotherboardSettingsStore
	@StateObject private var purchaseManager: PurchaseManager
	@StateObject private var store: AppStore

	init() {
		let sentryConfiguration = SentryConfiguration(bundle: .main)
		if sentryConfiguration.isConfigured {
			SentrySDK.start { options in
				options.dsn = sentryConfiguration.dsn
			}
		}

		#if DEBUG
		let environment = ProcessInfo.processInfo.environment
		let useMotherboardReviewFixture = environment["HANGTEN_REVIEW_MOTHERBOARD"] == "1"
		let transport: MotherboardTransport
		if useMotherboardReviewFixture {
			let samples = environment["HANGTEN_REVIEW_FREEFORM_SAMPLE_LOADS"]
				.map(SimulatedMotherboardTransport.samples(fromLoadScript:)) ?? []
			if samples.isEmpty {
				transport = SimulatedMotherboardTransport()
			} else {
				transport = SimulatedMotherboardTransport(samples: samples, streamInterval: .milliseconds(150))
			}
		} else {
			transport = CoreBluetoothMotherboardTransport()
		}
		#else
		let transport: MotherboardTransport = CoreBluetoothMotherboardTransport()
		#endif
		let motherboardBluetoothService = MotherboardBluetoothService(
			transport: transport
		)
		let motherboardSettingsStore = MotherboardSettingsStore()
		let workoutSessionStore: WorkoutSessionStore
		#if DEBUG
		if environment["HANGTEN_REVIEW_FAIL_LOCAL_SAVE"] == "1" {
			workoutSessionStore = WorkoutSessionStore(
				directory: Bundle.main.bundleURL.appendingPathComponent("Info.plist").appendingPathComponent("unwritable")
			)
		} else {
			workoutSessionStore = WorkoutSessionStore()
		}
		#else
		workoutSessionStore = WorkoutSessionStore()
		#endif
		#if DEBUG
		if let reviewedFreeWorkouts = environment["HANGTEN_REVIEW_FREE_WORKOUTS_USED"].flatMap(Int.init) {
			let bounded = min(max(reviewedFreeWorkouts, 0), 2)
			// Reset receipt-backed state too so review fixtures don't inherit a prior receipt.
			UserDefaults.standard.removeObject(forKey: "HangTen.freeWorkoutAccessReceipt.v1")
			UserDefaults.standard.set(bounded, forKey: "HangTen.freeWorkoutsUsed.v1")
		}
		#endif
		let workoutAccessStore = WorkoutAccessStore()
		#if DEBUG
		let purchaseManager: PurchaseManager
		if environment["HANGTEN_REVIEW_STOREKIT"] == "1" {
			purchaseManager = PurchaseManager(client: ReviewStoreKitClient(
				verifiedPurchase: environment["HANGTEN_REVIEW_VERIFIED_PURCHASE"] == "1",
				verifiedRestore: environment["HANGTEN_REVIEW_VERIFIED_RESTORE"] == "1",
				purchaseOutcome: environment["HANGTEN_REVIEW_PURCHASE_OUTCOME"],
				productLoadFailures: environment["HANGTEN_REVIEW_PRODUCT_LOAD_FAILURES"].flatMap(Int.init) ?? 0,
				restoreOutcome: environment["HANGTEN_REVIEW_RESTORE_OUTCOME"]
			))
		} else {
			purchaseManager = PurchaseManager()
		}
		#else
		let purchaseManager = PurchaseManager()
		#endif
		#if DEBUG
		let customRoutineStore: CustomRoutineStoring?
		if environment["HANGTEN_REVIEW_ISOLATED_CUSTOM_ROUTINES"] == "1" {
			// This named launch clears prior isolated state without touching the athlete's library.
			let reviewKey = "HangTen.review.customRoutines.v2"
			UserDefaults.standard.removeObject(forKey: reviewKey)
			let reviewStore = CustomRoutineStore(key: reviewKey)
			if environment["HANGTEN_REVIEW_CUSTOM_ROUTINE_FIXTURE"] == "earlier-set" {
				do {
					try reviewStore.save(Self.earlierSetReviewRoutine)
				} catch {
					fatalError("HANGTEN_REVIEW_CUSTOM_ROUTINE_FIXTURE=earlier-set is invalid: \(error)")
				}
			}
			customRoutineStore = reviewStore
		} else {
			customRoutineStore = nil
		}
		#else
		let customRoutineStore: CustomRoutineStoring? = nil
		#endif
		let telemetry = TelemetryComposition.make(bundle: .main)
        let dofek = DofekConnection(configuration: Self.dofekConfiguration(bundle: .main))

		_motherboardBluetoothService = StateObject(wrappedValue: motherboardBluetoothService)
		_motherboardSettingsStore = StateObject(wrappedValue: motherboardSettingsStore)
		_purchaseManager = StateObject(wrappedValue: purchaseManager)
		_store = StateObject(wrappedValue: AppStore(
			workoutSessionStore: workoutSessionStore,
			customRoutineStore: customRoutineStore,
			workoutAccessStore: workoutAccessStore,
			purchaseManager: purchaseManager,
            dofekConnection: dofek,
			telemetry: telemetry
		))

		#if DEBUG
		if useMotherboardReviewFixture,
           environment["HANGTEN_REVIEW_SENSOR_DISCONNECTED"] != "1" {
			motherboardBluetoothService.connect()
		}
		#endif
	}

    var body: some Scene {
        WindowGroup {
            Group {
                #if DEBUG
                if Self.isUnitTestHost {
                    // Cold RealityKit shader compilation can block the main
                    // queue and starve unrelated asynchronous unit tests.
                    EmptyView()
                } else if ProcessInfo.processInfo.environment["HANGTEN_REVIEW_GRIP_MODEL"] == "1" {
                    GripHandModelReviewView()
                } else {
                    RootView()
                }
                #else
                RootView()
                #endif
            }
                .environmentObject(store)
				.environmentObject(motherboardBluetoothService)
				.environmentObject(motherboardSettingsStore)
				.task {
                    #if DEBUG
                    guard !Self.isUnitTestHost else { return }
                    #endif
					await purchaseManager.prepare()
				}
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                store.dofekConnection.resumeUploads()
            }
        }
    }

    private static func dofekConfiguration(bundle: Bundle) -> DofekConfiguration {
        #if DEBUG
        if isUnitTestHost {
            return DofekConfiguration(clientID: "", callbackHost: "", enabled: false)
        }
        #endif
        let clientID = bundle.object(forInfoDictionaryKey: "DOFEK_CLIENT_ID") as? String ?? ""
        let callbackHost = bundle.object(forInfoDictionaryKey: "DOFEK_CALLBACK_HOST") as? String ?? ""
        let entitlements = bundle.object(forInfoDictionaryKey: "HANGTEN_APP_ENTITLEMENTS") as? String ?? ""
        let enabled = entitlements == "HangTen/HangTen.Dofek.entitlements"
            && !clientID.isEmpty && !callbackHost.isEmpty
        return DofekConfiguration(clientID: clientID, callbackHost: callbackHost, enabled: enabled)
    }
}

#if DEBUG
@MainActor
private final class ReviewStoreKitClient: StoreKitClient {
	private enum ReviewError: Error {
		case purchaseFailed
		case productLoadFailed
		case restoreFailed
	}

	private let verifiedPurchase: Bool
	private let verifiedRestore: Bool
	private let purchaseOutcome: String?
	private var productLoadFailuresRemaining: Int
	private let restoreOutcome: String?
	private var hasEntitlement = false

	init(
		verifiedPurchase: Bool,
		verifiedRestore: Bool,
		purchaseOutcome: String?,
		productLoadFailures: Int,
		restoreOutcome: String?
	) {
		self.verifiedPurchase = verifiedPurchase
		self.verifiedRestore = verifiedRestore
		self.purchaseOutcome = purchaseOutcome
		productLoadFailuresRemaining = productLoadFailures
		self.restoreOutcome = restoreOutcome
	}

	func loadProduct(id: String) async throws -> PurchaseProduct? {
		if productLoadFailuresRemaining > 0 {
			productLoadFailuresRemaining -= 1
			throw ReviewError.productLoadFailed
		}
		return PurchaseProduct(id: id, displayPrice: "$2.99")
	}

	func currentEntitlement(for productID: String) async throws -> StoreKitTransaction? {
		guard hasEntitlement else { return nil }
		return .verified(productID: productID)
	}

	func purchase(productID: String) async -> StoreKitPurchaseResult {
		if verifiedPurchase {
			hasEntitlement = true
			return .success(.verified(productID: productID))
		}

		switch purchaseOutcome {
		case "pending":
			return .pending
		case "failed":
			return .failed(ReviewError.purchaseFailed)
		default:
			return .userCancelled
		}
	}

	func restorePurchases() async throws {
		if restoreOutcome == "failed" {
			throw ReviewError.restoreFailed
		}
		hasEntitlement = verifiedRestore
	}

	func transactionUpdates() -> AsyncStream<StoreKitTransaction> {
		AsyncStream { continuation in
			continuation.finish()
		}
	}

	func finish(_ transaction: StoreKitTransaction) async {}
}

/// The one named isolated-store fixture used by planner review tests.
private extension HangTenApp {
	static var earlierSetReviewRoutine: CustomRoutineDefinition {
		func work(id: String, title: String) -> WorkoutStepDefinition {
			WorkoutStepDefinition(
				id: id,
				title: title,
				instruction: "",
				accessory: "",
				duration: 10,
				phase: .hang,
				segments: [.init(kind: .work,
					target: .fromLegacyTargets([.kind(.jug)]),
					timing: .fixed,
					duration: 10)]
			)
		}
		return CustomRoutineDefinition(
			id: "custom.review.earlier-set",
			title: "Set range review",
			subtitle: "",
			difficulty: nil,
			category: nil,
			tags: [],
			targetMode: .generic,
			steps: [
				work(id: "single", title: "Single"),
				work(id: "hang", title: "Hang"),
				WorkoutStepDefinition(
					id: "rest",
					title: "Rest",
					instruction: "",
					accessory: "",
					duration: 3,
					phase: .rest,
					segments: [.init(kind: .rest, target: nil, timing: .fixed, duration: 3)]
				),
				work(id: "finish", title: "Finish")
			],
			sets: [
				.init(id: "earlier", stepIDs: ["single"], repeatCount: 2),
				.init(id: "later", stepIDs: ["hang", "rest", "finish"], repeatCount: 3)
			]
		)
	}
}
#endif
