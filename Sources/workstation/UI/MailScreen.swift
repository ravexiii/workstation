import SwiftUI
import WorkStationKit

/** Почта: что сейчас, вход (одна попытка на нажатие), какие письма не считаются, последнее новое письмо. */
struct MailScreen: View {
    @ObservedObject var model: AppModel
    @State private var server = ""
    @State private var login = ""
    @State private var password = ""
    @State private var isConfirmingDisconnect = false
    @Environment(\.m3) private var m3

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ScreenHeader(title: "Почта", subtitle: "Outlook / Exchange в сети компании — счётчик на LCD и всплывашка о новом письме")
            MCard {
                VStack(alignment: .leading, spacing: 12) {
                    CardHeader(title: "Сейчас", systemImage: "envelope") {
                        if model.isMailConnected {
                            Button("Открыть Outlook", action: model.openMailInBrowser).buttonStyle(.textOnly)
                        }
                    }
                    InfoRow(label: "Состояние", value: model.status.mailText)
                    if let login = model.mailLogin { InfoRow(label: "Учётка", value: login) }
                    if let server = model.mailServer, model.isMailConnected { InfoRow(label: "Сервер", value: server) }
                    InfoRow(label: "Не считаются", value: describe(model.profile.mail.exclude))
                }
            }
            MCard(style: .outlined) {
                VStack(alignment: .leading, spacing: 14) {
                    Text(model.isMailConnected ? "Войти заново" : "Подключить почту").font(M3Font.titleMedium)
                        .foregroundStyle(Color(m3.onSurface))
                    MTextField(label: "Сервер", text: $server, prompt: "https://mail.company.com/owa/",
                               caption: "Адрес Outlook в браузере — подойдёт ссылка из адресной строки")
                    MTextField(label: "Логин", text: $login, prompt: loginPrompt)
                    MTextField(label: "Пароль", text: $password, prompt: model.profile.texts.passwordHint, isSecure: true,
                               caption: "Проверяется одной попыткой и хранится только в вашей связке ключей. Почта открывается из: \(model.profile.texts.networkHint).")
                    HStack {
                        Button(model.isMailConnected ? "Войти заново" : "Подключить") {
                            Task { if await model.logInToMail(server: server, login: login, password: password) { password = "" } }
                        }
                        .buttonStyle(.filled)
                        .disabled(server.isEmpty || login.isEmpty || password.isEmpty || model.isBusy)
                        Spacer()
                        if model.isMailConnected {
                            Button("Отключить почту…") { isConfirmingDisconnect = true }
                                .buttonStyle(.textOnly)
                                .disabled(model.isBusy)
                        }
                    }
                }
            }
            if let mail = model.lastNewMail {
                MCard {
                    VStack(alignment: .leading, spacing: 6) {
                        CardHeader(title: "Последнее новое письмо", systemImage: "envelope.open")
                        Text(mail.sender).font(M3Font.titleSmall).foregroundStyle(Color(m3.onSurface))
                        Text(mail.subject).font(M3Font.bodyLarge).foregroundStyle(Color(m3.onSurface))
                        if let preview = mail.preview {
                            Text(preview).font(M3Font.bodyMedium).foregroundStyle(Color(m3.onSurfaceVariant)).lineLimit(4)
                        }
                    }
                }
            }
        }
        .onAppear {
            server = model.mailServer ?? ""
            login = model.mailLogin ?? ""
        }
        .confirmationDialog("Отключить почту?", isPresented: $isConfirmingDisconnect) {
            Button("Отключить", role: .destructive, action: model.disconnectMail)
        } message: {
            Text("Значок почты пропадёт с LCD, пароль удалится из связки ключей.")
        }
    }

    private var loginPrompt: String {
        model.profile.mail.loginDomain.map { "\($0)\\логин — домен можно не писать" } ?? "ДОМЕН\\логин"
    }
}
