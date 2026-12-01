import SwiftUI
import UIKit

enum TeacherMode: Equatable {
    case home
    case localHost
    case remotePC(String)
}

struct ContentView: View {
    @StateObject private var server = LocalHTTPServer()
    @AppStorage("ct_teacher_remote_url") private var savedRemoteUrl: String = ""

    @State private var mode: TeacherMode = .home
    @State private var remoteInput: String = ""
    @State private var errorMsg: String? = nil
    @State private var showQRSheet: Bool = false
    @State private var showScanner: Bool = false
    @State private var showStopConfirm: Bool = false
    @State private var copiedToast: Bool = false
    @State private var selectedEndpointIndex: Int = 0
    @State private var webViewReloadId = UUID()
    @State private var bgTaskId: UIBackgroundTaskIdentifier = .invalid

    private let bgColor = Color(red: 0.965, green: 0.973, blue: 0.984)
    private let primaryColor = Color(red: 0.145, green: 0.388, blue: 0.922)
    private let borderColor = Color(red: 0.886, green: 0.910, blue: 0.941)
    private let textColor = Color(red: 0.059, green: 0.090, blue: 0.165)

    private var currentEndpointIP: String {
        if server.endpoints.indices.contains(selectedEndpointIndex) {
            return server.endpoints[selectedEndpointIndex].ip
        }
        return server.endpoints.first?.ip ?? NetworkUtils.getLocalIPs().first ?? "127.0.0.1"
    }

    private var currentStudentURL: String {
        "http://\(currentEndpointIP):\(server.port)"
    }

    private var currentRoomCode: String {
        RoomCode.encode(ip: currentEndpointIP, port: server.port)
    }

    var body: some View {
        ZStack {
            bgColor.ignoresSafeArea()

            switch mode {
            case .home:
                homeScreen
            case .localHost:
                localHostScreen
            case .remotePC(let url):
                remoteScreen(url: url)
            }

            if copiedToast {
                VStack {
                    Spacer()
                    Text("Код скопирован")
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Color.black.opacity(0.85))
                        .cornerRadius(10)
                        .padding(.bottom, 28)
                }
                .transition(.opacity)
            }
        }
        .preferredColorScheme(.light)
        .onAppear {
            if remoteInput.isEmpty && !savedRemoteUrl.isEmpty { remoteInput = savedRemoteUrl }
            server.refreshEndpoints()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            server.refreshEndpoints()
            endBgTask()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            if server.isRunning {
                beginBgTask()
            }
        }
        .sheet(isPresented: $showQRSheet) { qrModalSheet }
        .sheet(isPresented: $showScanner) {
            QRScannerView(
                onScanned: { code in
                    showScanner = false
                    remoteInput = code.trimmingCharacters(in: .whitespacesAndNewlines)
                    connectRemote()
                },
                onCancel: { showScanner = false }
            )
            .ignoresSafeArea()
        }
        .alert("Остановить сервер?", isPresented: $showStopConfirm) {
            Button("Отмена", role: .cancel) {}
            Button("Остановить", role: .destructive) { stopLocalHost() }
        } message: {
            Text("Ученики потеряют связь с контрольной. Все уже сданные оценки сохранятся в базе.")
        }
    }

    private var homeScreen: some View {
        ScrollView {
            VStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 10) {
                        Text("К")
                            .font(.headline.bold())
                            .foregroundColor(.white)
                            .frame(width: 36, height: 36)
                            .background(primaryColor)
                            .cornerRadius(9)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("КлассТест Учитель")
                                .font(.title3.bold())
                                .foregroundColor(textColor)
                            Text("Автономный сервер без ПК и Python")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Код подключения (Точка доступа / Wi-Fi)")
                                .font(.caption.weight(.medium))
                                .foregroundColor(.secondary)
                            Spacer()
                            Button("Обновить") { server.refreshEndpoints() }
                                .font(.caption.weight(.semibold))
                                .foregroundColor(primaryColor)
                        }

                        if server.endpoints.isEmpty {
                            Text("Включите «Режим модема» (Точку доступа) или Wi-Fi в Настройках iPhone")
                                .font(.footnote)
                                .foregroundColor(.orange)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.orange.opacity(0.08))
                                .cornerRadius(8)
                        } else {
                            ForEach(server.endpoints) { ep in
                                let code = RoomCode.encode(ip: ep.ip, port: server.port)
                                HStack {
                                    Circle().fill(Color.green).frame(width: 8, height: 8)
                                    Text(ep.label)
                                        .font(.footnote.weight(.semibold))
                                        .foregroundColor(textColor)
                                    Spacer()
                                    Text(code.isEmpty ? ep.ip : "Код: \(code)")
                                        .font(.system(.subheadline, design: .monospaced).bold())
                                        .foregroundColor(primaryColor)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                                .background(bgColor)
                                .cornerRadius(8)
                            }
                        }
                    }

                    if let errorMsg {
                        Text(errorMsg).font(.caption).foregroundColor(.red)
                    }

                    Button(action: startLocalHost) {
                        HStack(spacing: 8) {
                            Image(systemName: "play.fill")
                            Text("Запустить сервер на iPhone")
                                .font(.body.weight(.semibold))
                        }
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 15)
                        .background(primaryColor)
                        .cornerRadius(10)
                    }

                    Text("Включите «Режим модема» на iPhone — ученики подключатся к вашей точке доступа и войдут в приложение в 1 нажатие (или по коду класса / QR) без ввода IP и без интернета.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(22)
                .background(Color.white)
                .cornerRadius(14)
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(borderColor, lineWidth: 1))
                .shadow(color: Color.black.opacity(0.04), radius: 6, y: 2)

                VStack(alignment: .leading, spacing: 12) {
                    Text("Или подключиться к другому серверу")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(textColor)

                    TextField("Код класса, напр. AEC5", text: $remoteInput)
                        .foregroundColor(textColor)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .disableAutocorrection(true)
                        .padding(11)
                        .background(Color.white)
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(borderColor, lineWidth: 1.2))
                        .onSubmit { connectRemote() }

                    HStack(spacing: 10) {
                        Button(action: connectRemote) {
                            Text("Открыть панель")
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(primaryColor)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .background(primaryColor.opacity(0.08))
                                .cornerRadius(8)
                        }

                        Button(action: { showScanner = true }) {
                            Image(systemName: "qrcode.viewfinder")
                                .font(.body.weight(.semibold))
                                .foregroundColor(textColor)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 11)
                                .background(Color.white)
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(borderColor, lineWidth: 1.2))
                        }
                    }
                }
                .padding(18)
                .background(Color.white)
                .cornerRadius(14)
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(borderColor, lineWidth: 1))
            }
            .padding(18)
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
        }
    }

    private var localHostScreen: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Circle().fill(Color.green).frame(width: 9, height: 9)
                    Button(action: copyCurrentCode) {
                        Text(currentRoomCode.isEmpty ? "Сервер активен" : "Код: \(currentRoomCode)")
                            .font(.system(.subheadline, design: .monospaced).bold())
                            .foregroundColor(textColor)
                            .lineLimit(1)
                    }
                }
                Spacer()
                Button(action: {
                    server.refreshEndpoints()
                    showQRSheet = true
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: "qrcode")
                        Text("QR / Код")
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundColor(primaryColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(primaryColor.opacity(0.1))
                    .cornerRadius(7)
                }
                Button(action: { showStopConfirm = true }) {
                    Text("Стоп")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.red)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.red.opacity(0.1))
                        .cornerRadius(7)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.white)

            Divider()

            TeacherWebView(urlString: server.localAutoLoginTeacherURL) { err in
                errorMsg = err
            }
            .id(webViewReloadId)
        }
    }

    private func remoteScreen(url: String) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(RoomCode.friendlyLabel(for: url))
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                Spacer()
                Button("Назад") { mode = .home }
                    .font(.caption.weight(.semibold))
                    .foregroundColor(primaryColor)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(Color.white)

            Divider()

            TeacherWebView(urlString: url) { err in
                errorMsg = err
                mode = .home
            }
            .id(webViewReloadId)
        }
    }

    private var qrModalSheet: some View {
        NavigationView {
            VStack(spacing: 16) {
                if server.endpoints.count > 1 {
                    Picker("Сеть", selection: $selectedEndpointIndex) {
                        ForEach(Array(server.endpoints.enumerated()), id: \.offset) { idx, ep in
                            let c = RoomCode.encode(ip: ep.ip, port: server.port)
                            Text(c.isEmpty ? ep.label : "\(ep.label) (\(c))").tag(idx)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal)
                }

                if let qrImg = NetworkUtils.generateQRUIImage(text: currentStudentURL, scale: 14) {
                    Image(uiImage: qrImg)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 280, maxHeight: 280)
                        .background(Color.white)
                        .cornerRadius(12)
                        .shadow(color: Color.black.opacity(0.08), radius: 8, y: 3)
                }

                if !currentRoomCode.isEmpty {
                    VStack(spacing: 4) {
                        Text("Код класса (без IP)")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Text(currentRoomCode)
                            .font(.system(size: 34, weight: .bold, design: .monospaced))
                            .foregroundColor(primaryColor)
                    }
                }

                Text("В приложении учеников сервер также определяется автоматически в 1 нажатие.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)

                HStack(spacing: 12) {
                    Button(action: copyCurrentCode) {
                        Label("Копировать код", systemImage: "doc.on.doc")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 11)
                            .background(primaryColor)
                            .cornerRadius(9)
                    }

                    Button(action: { server.refreshEndpoints() }) {
                        Label("Обновить", systemImage: "arrow.clockwise")
                            .font(.subheadline.weight(.medium))
                            .foregroundColor(textColor)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 11)
                            .background(Color.white)
                            .overlay(RoundedRectangle(cornerRadius: 9).stroke(borderColor, lineWidth: 1.2))
                    }
                }

                Text("Не сворачивайте приложение и не блокируйте экран iPhone, пока идёт контрольная.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)

                Spacer()
            }
            .padding(.top, 20)
            .background(bgColor.ignoresSafeArea())
            .navigationTitle("Подключение учеников")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Готово") { showQRSheet = false }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func startLocalHost() {
        errorMsg = nil
        if server.start(preferredPort: 8000) {
            UIApplication.shared.isIdleTimerDisabled = true
            selectedEndpointIndex = 0
            webViewReloadId = UUID()
            mode = .localHost
        } else {
            errorMsg = server.lastError ?? "Не удалось запустить сервер"
        }
    }

    private func stopLocalHost() {
        server.stop()
        endBgTask()
        UIApplication.shared.isIdleTimerDisabled = false
        mode = .home
    }

    private func copyCurrentCode() {
        UIPasteboard.general.string = currentRoomCode.isEmpty ? currentStudentURL : currentRoomCode
        withAnimation { copiedToast = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            withAnimation { copiedToast = false }
        }
    }

    private func connectRemote() {
        let resolved = RoomCode.resolveInput(remoteInput)
        guard !resolved.isEmpty else {
            errorMsg = "Введите код класса, например AEC5"
            return
        }
        let teacherUrl = resolved.hasSuffix("/teacher") ? resolved : resolved + "/teacher"
        errorMsg = nil
        let friendly = RoomCode.friendlyCode(for: resolved)
        savedRemoteUrl = friendly.isEmpty ? resolved : friendly
        remoteInput = savedRemoteUrl
        webViewReloadId = UUID()
        mode = .remotePC(teacherUrl)
    }

    private func beginBgTask() {
        guard bgTaskId == .invalid else { return }
        bgTaskId = UIApplication.shared.beginBackgroundTask(withName: "ClassTestServer") {
            self.endBgTask()
        }
    }

    private func endBgTask() {
        if bgTaskId != .invalid {
            UIApplication.shared.endBackgroundTask(bgTaskId)
            bgTaskId = .invalid
        }
    }
}
