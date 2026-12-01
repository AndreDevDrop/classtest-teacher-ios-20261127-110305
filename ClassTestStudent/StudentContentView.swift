import SwiftUI
import UIKit

struct StudentContentView: View {
    @StateObject private var discovery = ServerDiscovery()
    @StateObject private var bridge = StudentWebBridge()
    @AppStorage("ct_student_last_code") private var savedCode: String = ""

    @State private var inputText: String = ""
    @State private var activeURL: String? = nil
    @State private var errorMsg: String? = nil
    @State private var toastMsg: String? = nil
    @State private var showScanner: Bool = false
    @State private var showBlackShield: Bool = false
    @State private var internalDialogOpen: Bool = false
    @State private var reloadId = UUID()

    private let bgColor = Color(red: 0.965, green: 0.973, blue: 0.984)
    private let primaryColor = Color(red: 0.145, green: 0.388, blue: 0.922)
    private let borderColor = Color(red: 0.886, green: 0.910, blue: 0.941)
    private let textColor = Color(red: 0.059, green: 0.090, blue: 0.165)
    private let mutedColor = Color(red: 0.392, green: 0.455, blue: 0.545)
    private let greenColor = Color(red: 0.082, green: 0.502, blue: 0.239)

    var body: some View {
        ZStack {
            bgColor.ignoresSafeArea()

            if let url = activeURL {
                examWebScreen(url: url)
            } else {
                connectScreen
            }

            if showBlackShield {
                Color.black.ignoresSafeArea()
            }

            if let toastMsg {
                VStack {
                    Spacer()
                    Text(toastMsg)
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Color.black.opacity(0.86))
                        .cornerRadius(10)
                        .padding(.bottom, 30)
                }
                .transition(.opacity)
            }
        }
        .preferredColorScheme(.light)
        .onAppear {
            if inputText.isEmpty && !savedCode.isEmpty { inputText = savedCode }
            discovery.startScan()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            handleAppInterrupt(reason: "Потеря фокуса окна (iOS)")
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            handleAppInterrupt(reason: "Сворачивание приложения (iOS)")
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            if !UIScreen.main.isCaptured {
                showBlackShield = false
            }
            if activeURL == nil {
                discovery.startScan()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.userDidTakeScreenshotNotification)) { _ in
            guard activeURL != nil else { return }
            bridge.checkExamActive { active in
                if active {
                    bridge.notifyNativeViolation("Попытка сделать скриншот (iOS)")
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIScreen.capturedDidChangeNotification)) { _ in
            guard activeURL != nil else { return }
            if UIScreen.main.isCaptured {
                bridge.checkExamActive { active in
                    if active {
                        showBlackShield = true
                        bridge.notifyNativeViolation("Запись или трансляция экрана (iOS)")
                    }
                }
            } else {
                showBlackShield = false
            }
        }
        .sheet(isPresented: $showScanner) {
            QRScannerView(
                onScanned: { scanned in
                    showScanner = false
                    inputText = scanned.trimmingCharacters(in: .whitespacesAndNewlines)
                    connectToInput()
                },
                onCancel: { showScanner = false }
            )
            .ignoresSafeArea()
        }
    }

    private var connectScreen: some View {
        ScrollView {
            VStack {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        Text("К")
                            .font(.headline.bold())
                            .foregroundColor(.white)
                            .frame(width: 36, height: 36)
                            .background(primaryColor)
                            .cornerRadius(9)
                        Text("КлассТест")
                            .font(.title2.bold())
                            .foregroundColor(textColor)
                    }

                    // Автопоиск учителя в сети / точке доступа
                    VStack(alignment: .leading, spacing: 8) {
                        if !discovery.servers.isEmpty {
                            ForEach(discovery.servers) { srv in
                                Button(action: {
                                    connectDirectly(url: srv.baseURL, saveCode: srv.code)
                                }) {
                                    HStack(spacing: 8) {
                                        Circle().fill(Color.green).frame(width: 9, height: 9)
                                        Text(srv.code.isEmpty ? "Учитель найден — Войти" : "Учитель найден (Код: \(srv.code))")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundColor(greenColor)
                                        Spacer()
                                        Text("Войти →")
                                            .font(.caption.weight(.bold))
                                            .foregroundColor(greenColor)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 11)
                                    .background(Color.green.opacity(0.09))
                                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.green.opacity(0.35), lineWidth: 1.2))
                                    .cornerRadius(9)
                                }
                            }
                        } else if discovery.isScanning {
                            HStack(spacing: 8) {
                                ProgressView().scaleEffect(0.85)
                                Text("Поиск сервера учителя в сети...")
                                    .font(.caption)
                                    .foregroundColor(mutedColor)
                            }
                        }

                        HStack {
                            Spacer()
                            Button(discovery.servers.isEmpty ? "Найти сервер автоматически" : "Обновить поиск") {
                                discovery.startScan()
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundColor(primaryColor)
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Код класса (или автопоиск выше)")
                            .font(.caption.weight(.medium))
                            .foregroundColor(mutedColor)

                        TextField("Код с экрана учителя, напр. AEC5", text: $inputText)
                            .foregroundColor(textColor)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                            .padding(12)
                            .background(Color.white)
                            .overlay(RoundedRectangle(cornerRadius: 9).stroke(borderColor, lineWidth: 1.2))
                            .onSubmit { connectToInput() }
                    }

                    if let errorMsg {
                        Text(errorMsg)
                            .font(.caption)
                            .foregroundColor(.red)
                    }

                    Button(action: connectToInput) {
                        Text("Подключиться")
                            .font(.body.weight(.semibold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(primaryColor)
                            .cornerRadius(10)
                    }

                    Button(action: { showScanner = true }) {
                        HStack(spacing: 8) {
                            Image(systemName: "qrcode.viewfinder")
                            Text("Сканировать QR-код")
                                .font(.body.weight(.medium))
                        }
                        .foregroundColor(textColor)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(Color.white)
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(borderColor, lineWidth: 1.2))
                        .cornerRadius(10)
                    }
                }
                .padding(20)
                .background(Color.white)
                .cornerRadius(16)
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(borderColor, lineWidth: 1))
                .shadow(color: Color.black.opacity(0.05), radius: 8, y: 3)
                .frame(maxWidth: 440)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
        }
        .onTapGesture {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
    }

    private func examWebScreen(url: String) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(RoomCode.friendlyLabel(for: url))
                    .font(.system(.caption, design: .monospaced).weight(.semibold))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                Spacer()
                Button("Сменить сервер") {
                    bridge.checkExamActive { active in
                        if active {
                            showToast("Нельзя сменить сервер во время теста")
                        } else {
                            disconnectToConnectScreen(error: nil)
                        }
                    }
                }
                .font(.caption.weight(.bold))
                .foregroundColor(primaryColor)
                .padding(.vertical, 4)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color.white)

            Divider()

            StudentWebView(
                urlString: url,
                bridge: bridge,
                onDialogStateChanged: { isOpen in
                    internalDialogOpen = isOpen
                },
                onLoadError: { err in
                    disconnectToConnectScreen(error: err)
                }
            )
            .id(reloadId)
        }
    }

    private func connectToInput() {
        let resolved = RoomCode.resolveInput(inputText)
        guard !resolved.isEmpty else {
            errorMsg = "Введите код класса с экрана учителя, например AEC5"
            return
        }
        let cleanCode = RoomCode.friendlyCode(for: resolved)
        connectDirectly(url: resolved, saveCode: cleanCode)
    }

    private func connectDirectly(url: String, saveCode: String) {
        errorMsg = nil
        if !saveCode.isEmpty {
            savedCode = saveCode
        }
        discovery.stopScan()
        UIApplication.shared.isIdleTimerDisabled = true
        reloadId = UUID()
        activeURL = url
    }

    private func disconnectToConnectScreen(error: String?) {
        bridge.stopLoading()
        UIApplication.shared.isIdleTimerDisabled = false
        showBlackShield = false
        activeURL = nil
        errorMsg = error
        if !savedCode.isEmpty { inputText = savedCode }
        discovery.startScan()
    }

    private func handleAppInterrupt(reason: String) {
        guard activeURL != nil, !internalDialogOpen else { return }
        bridge.checkExamActive { active in
            if active {
                showBlackShield = true
                bridge.notifyNativeViolation(reason)
            }
        }
    }

    private func showToast(_ msg: String) {
        withAnimation { toastMsg = msg }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            withAnimation {
                if toastMsg == msg { toastMsg = nil }
            }
        }
    }
}
