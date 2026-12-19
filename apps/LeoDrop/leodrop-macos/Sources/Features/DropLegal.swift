import AppKit
import SwiftUI

/// 隐私政策和用户协议：LeoDrop 不上传任何内容，文本随界面语言切换。
enum DropLegalText {
    static var isEnglish: Bool { DropLanguageStore.drop.currentCode.hasPrefix("en") }

    private static var language: DropLanguage { DropLanguageStore.drop.current }

    static var privacyTitle: String {
        switch language {
        case .en: return "Privacy Policy"
        case .de: return "Datenschutz"
        case .fr: return "Politique de confidentialité"
        case .es: return "Política de privacidad"
        case .zh: return "隐私政策"
        }
    }

    static var termsTitle: String {
        switch language {
        case .en: return "Terms of Use"
        case .de: return "Nutzungsbedingungen"
        case .fr: return "Conditions d’utilisation"
        case .es: return "Condiciones de uso"
        case .zh: return "用户协议"
        }
    }

    static var privacy: String {
        switch language {
        case .de: return dePrivacy
        case .fr: return frPrivacy
        case .es: return esPrivacy
        default: break
        }
        if isEnglish {
            return """
            LeoDrop is a local-network delivery tool. It does not require an account and does not send your files, messages, device names, or folder paths to any server.

            What stays on this Mac
            · The folder you choose, the files in Share and Accept, and the messages you send are stored only on this Mac.
            · Pairing records, device aliases, the current pairing code, and your language choice are stored in the app's local preferences.
            · The app broadcasts a Bonjour service on the local network so paired devices can find it. The broadcast contains the device name and port only.

            Network access
            · Transfers go directly between devices over a local network or peer-to-peer Wi-Fi over TCP.
            · No cloud relay, analytics SDK, advertising SDK, or crash-reporting service is included.
            · The app does not request access to contacts, photos, the microphone, or the camera.

            Deleting data
            · Remove files in Finder or from inside the app. Removing the app and its preferences clears pairing records and settings.

            Contact
            If you have questions about privacy, email leogotocool@qq.com.
            """
        }
        return """
        LeoDrop 是局域网投递工具，不需要账号，也不会把文件、消息、设备名称或目录路径上传到任何服务器。

        留在这台 Mac 上的内容
        · 你选择的根目录、Share 与 Accept 里的文件、发出的消息，只存在这台 Mac 上。
        · 配对记录、设备备注名、当前配对码、界面语言保存在 App 的本地偏好里。
        · App 会在局域网广播 Bonjour 服务，方便已配对设备发现；广播内容只有设备名称和端口。

        网络访问
        · 传输只在局域网或点对点 Wi-Fi 连接的设备之间通过 TCP 直连。
        · 没有云端中转、统计 SDK、广告 SDK 或崩溃上报服务。
        · 不会请求通讯录、照片、麦克风或相机权限。

        删除数据
        · 文件可在 Finder 或 App 内删除。删除 App 及其偏好后，配对记录和设置一并清除。

        联系
        隐私相关问题可发邮件到 leogotocool@qq.com。
        """
    }

    static var terms: String {
        switch language {
        case .de: return deTerms
        case .fr: return frTerms
        case .es: return esTerms
        default: break
        }
        if isEnglish {
            return """
            LeoDrop delivers files and short messages between devices you have paired over a local network or peer-to-peer Wi-Fi.

            Your responsibilities
            · Only pair devices you control or trust.
            · You are responsible for the files and messages you send, and for keeping backups of anything important.
            · Do not use the app to distribute content you have no right to share.

            How it works
            · Files placed in Share are visible to paired devices. Files received from a device are stored under Accept/<device name>/.
            · Transfers require both devices to be powered on, online, and connected via a local network or peer-to-peer Wi-Fi.
            · Drop files are read-only snapshots: they can be removed or moved out, but not edited in place.

            No warranty
            LeoDrop is provided as is, without warranty of any kind. The author is not liable for data loss, transfer failure, or any damage arising from use of the app.

            Changes
            These terms may be updated with the app. Continued use means you accept the current version.

            Contact
            leogotocool@qq.com
            """
        }
        return """
        LeoDrop 在局域网或点对点 Wi-Fi 上已配对的设备之间投递文件和短消息。

        你需要负责
        · 只配对你自己控制或信任的设备。
        · 对你发送的文件和消息负责，重要内容请自行备份。
        · 不要用它分发你无权分享的内容。

        工作方式
        · 放进 Share 的文件对已配对设备可见；从某台设备收到的文件放在 Accept/<设备名>/ 下。
        · 传输要求双端开机、在线，并可通过局域网或点对点 Wi-Fi 连接。
        · 池内文件是只读快照：可以删除或移出，不能在原地编辑。

        免责
        LeoDrop 按现状提供，不附带任何明示或默示担保。作者不对数据丢失、传输失败或使用本 App 造成的损失承担责任。

        变更
        这些条款可能随 App 更新。继续使用即表示接受当前版本。

        联系
        leogotocool@qq.com
        """
    }


    // MARK: - 德语

    private static var dePrivacy: String {
        """
        LeoDrop ist ein Zustellwerkzeug für das lokale Netzwerk. Es braucht kein Konto und überträgt weder Dateien noch Nachrichten, Gerätenamen oder Ordnerpfade an einen Server.

        Was auf diesem Mac bleibt
        · Der gewählte Ordner, die Dateien in Share und Accept sowie gesendete Nachrichten liegen nur auf diesem Mac.
        · Kopplungseinträge, Geräte-Aliase, der aktuelle Kopplungscode und die Sprachwahl werden in den lokalen Einstellungen der App gespeichert.
        · Die App meldet einen Bonjour-Dienst im lokalen Netz an, damit gekoppelte Geräte sie finden. Gemeldet werden nur Gerätename und Port.

        Netzwerkzugriff
        · Übertragungen laufen direkt zwischen Geräten im selben lokalen Netz über TCP.
        · Es gibt keinen Cloud-Relay, kein Analyse-SDK, kein Werbe-SDK und keinen Absturzberichtsdienst.
        · Die App fragt keinen Zugriff auf Kontakte, Fotos, Mikrofon oder Kamera an.

        Daten löschen
        · Dateien lassen sich im Finder oder in der App löschen. Werden App und Einstellungen entfernt, werden auch Kopplungseinträge und Einstellungen gelöscht.

        Kontakt
        Fragen zum Datenschutz an leogotocool@qq.com.
        """
    }

    private static var deTerms: String {
        """
        LeoDrop stellt Dateien und kurze Nachrichten zwischen Geräten zu, die du im selben lokalen Netzwerk gekoppelt hast.

        Deine Verantwortung
        · Koppele nur Geräte, die du kontrollierst oder denen du vertraust.
        · Du bist für die gesendeten Dateien und Nachrichten verantwortlich und solltest wichtige Inhalte selbst sichern.
        · Nutze die App nicht, um Inhalte zu verbreiten, die du nicht teilen darfst.

        So funktioniert es
        · Dateien in Share sind für gekoppelte Geräte sichtbar. Von einem Gerät empfangene Dateien liegen unter Accept/<Gerätename>/.
        · Für die Übertragung müssen beide Geräte an, online und im selben lokalen Netzwerk sein.
        · Dateien im Drop sind schreibgeschützte Momentaufnahmen: Sie lassen sich löschen oder verschieben, aber nicht direkt bearbeiten.

        Keine Gewährleistung
        LeoDrop wird ohne jegliche ausdrückliche oder stillschweigende Gewährleistung bereitgestellt. Der Autor haftet nicht für Datenverlust, Übertragungsfehler oder Schäden aus der Nutzung der App.

        Änderungen
        Diese Bedingungen können mit App-Updates angepasst werden. Die weitere Nutzung gilt als Zustimmung zur aktuellen Fassung.

        Kontakt
        leogotocool@qq.com
        """
    }

    // MARK: - 法语

    private static var frPrivacy: String {
        """
        LeoDrop est un outil de livraison sur réseau local. Il ne demande aucun compte et n’envoie ni fichiers, ni messages, ni noms d’appareils, ni chemins de dossiers vers un serveur.

        Ce qui reste sur ce Mac
        · Le dossier choisi, les fichiers de Share et Accept et les messages envoyés restent uniquement sur ce Mac.
        · Les appairages, alias d’appareils, le code d’appairage actuel et la langue choisie sont enregistrés dans les préférences locales de l’app.
        · L’app annonce un service Bonjour sur le réseau local pour que les appareils appairés la trouvent. L’annonce contient seulement le nom de l’appareil et le port.

        Accès réseau
        · Les transferts passent directement entre appareils du même réseau local via TCP.
        · Aucun relais cloud, SDK d’analyse, SDK publicitaire ou service de rapport de plantage n’est inclus.
        · L’app ne demande pas l’accès aux contacts, aux photos, au microphone ni à la caméra.

        Supprimer les données
        · Les fichiers se suppriment dans le Finder ou dans l’app. Supprimer l’app et ses préférences efface aussi les appairages et les réglages.

        Contact
        Pour toute question sur la confidentialité : leogotocool@qq.com.
        """
    }

    private static var frTerms: String {
        """
        LeoDrop livre des fichiers et de courts messages entre les appareils que vous avez appairés sur le même réseau local.

        Vos responsabilités
        · N’appairez que des appareils que vous contrôlez ou auxquels vous faites confiance.
        · Vous êtes responsable des fichiers et messages envoyés, et de sauvegarder ce qui compte.
        · N’utilisez pas l’app pour diffuser des contenus que vous n’avez pas le droit de partager.

        Fonctionnement
        · Les fichiers placés dans Share sont visibles des appareils appairés. Les fichiers reçus d’un appareil sont stockés dans Accept/<nom de l’appareil>/.
        · Le transfert exige que les deux appareils soient allumés, en ligne et sur le même réseau local.
        · Les fichiers du Drop sont des instantanés en lecture seule : ils peuvent être supprimés ou déplacés, pas modifiés sur place.

        Absence de garantie
        LeoDrop est fourni en l’état, sans garantie d’aucune sorte. L’auteur n’est pas responsable des pertes de données, des échecs de transfert ou des dommages liés à l’utilisation de l’app.

        Modifications
        Ces conditions peuvent évoluer avec l’app. Continuer à l’utiliser vaut acceptation de la version en vigueur.

        Contact
        leogotocool@qq.com
        """
    }

    // MARK: - 西班牙语

    private static var esPrivacy: String {
        """
        LeoDrop es una herramienta de entrega en red local. No necesita cuenta y no envía archivos, mensajes, nombres de dispositivos ni rutas de carpetas a ningún servidor.

        Lo que se queda en este Mac
        · La carpeta elegida, los archivos de Share y Accept y los mensajes enviados solo existen en este Mac.
        · Los emparejamientos, alias de dispositivos, el código de emparejamiento actual y el idioma elegido se guardan en las preferencias locales de la app.
        · La app anuncia un servicio Bonjour en la red local para que los dispositivos emparejados la encuentren. El anuncio solo contiene el nombre del dispositivo y el puerto.

        Acceso a la red
        · Las transferencias van directamente entre dispositivos de la misma red local por TCP.
        · No hay relé en la nube, SDK de analítica, SDK de publicidad ni servicio de informes de fallos.
        · La app no solicita acceso a contactos, fotos, micrófono ni cámara.

        Borrar datos
        · Los archivos se pueden borrar en Finder o dentro de la app. Al borrar la app y sus preferencias se eliminan también los emparejamientos y los ajustes.

        Contacto
        Para dudas de privacidad: leogotocool@qq.com.
        """
    }

    private static var esTerms: String {
        """
        LeoDrop entrega archivos y mensajes cortos entre los dispositivos que hayas emparejado en la misma red local.

        Tu responsabilidad
        · Empareja solo dispositivos que controles o en los que confíes.
        · Eres responsable de los archivos y mensajes que envíes, y de hacer copias de lo importante.
        · No uses la app para distribuir contenido que no tengas derecho a compartir.

        Cómo funciona
        · Los archivos de Share son visibles para los dispositivos emparejados. Los recibidos de un dispositivo se guardan en Accept/<nombre del dispositivo>/.
        · La transferencia requiere que ambos dispositivos estén encendidos, en línea y en la misma red local.
        · Los archivos del Drop son instantáneas de solo lectura: se pueden borrar o mover, pero no editar en el sitio.

        Sin garantía
        LeoDrop se ofrece tal cual, sin garantía de ningún tipo. El autor no responde de pérdidas de datos, fallos de transferencia ni daños derivados del uso de la app.

        Cambios
        Estas condiciones pueden actualizarse con la app. Seguir usándola implica aceptar la versión vigente.

        Contacto
        leogotocool@qq.com
        """
    }
}

/// 内置法律文本阅读页。
struct DropLegalSheet: View {
    let title: String
    let bodyText: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Button(DropL("完成")) { dismiss() }
                    .buttonStyle(.bordered)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(16)

            ScrollView {
                Text(bodyText)
                    .font(.system(size: 12.5))
                    .lineSpacing(4)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(18)
            }
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(DropTheme.surfaceElevated)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(DropTheme.hairline, lineWidth: 1)
            )
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 18)
        .frame(width: 560, height: 520)
        .background(DropTheme.canvas)
    }
}
