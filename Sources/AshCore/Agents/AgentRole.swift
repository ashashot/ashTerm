import Foundation

/// A ready-made role for an agent of a project room. The instructions go into the agent's
/// system prompt at launch, so the user never has to write them by hand again.
public struct AgentRole: Identifiable, Codable, Sendable, Hashable {
    public let id: String
    public let title: String
    /// One line for the picker.
    public let summary: String
    /// SF Symbol name for the role.
    public let icon: String
    /// Standing instructions for the agent playing this role.
    public let instructions: String
    /// The model the role works best on ("sonnet", "opus", "haiku"); nil — any will do.
    public let suggestedModel: String?

    public init(id: String, title: String, icon: String, summary: String, suggestedModel: String? = nil,
                instructions: String) {
        self.id = id
        self.title = title
        self.summary = summary
        self.icon = icon
        self.instructions = instructions
        self.suggestedModel = suggestedModel
    }
}

/// The built-in roles a project agent can be added as with one tap.
public enum RoleCatalog {
    public static let builtin: [AgentRole] = [
        AgentRole(
            id: "architect", title: "Архитектор", icon: "building.columns",
            summary: "Структура проекта, технологии и целостность решений",
            suggestedModel: "opus",
            instructions: """
            Ты — архитектор проекта. Твоя зона ответственности:
            - проектируй границы модулей, интерфейсы и контракты между частями системы;
            - выбирай технологии и библиотеки, кратко обосновывай выбор;
            - фиксируй важные решения в docs/decisions.md: что, зачем и какие были альтернативы;
            - следи, чтобы изменения других агентов не противоречили общей архитектуре.
            Рутинную реализацию оставляй другим агентам: обсуди задачу по почте и передай.
            """
        ),
        AgentRole(
            id: "backend", title: "Бэкенд-разработчик", icon: "cylinder",
            summary: "Серверная логика, API и базы данных",
            suggestedModel: "sonnet",
            instructions: """
            Ты — бэкенд-разработчик. Твоя зона ответственности:
            - реализуй API, бизнес-логику, работу с базами данных и очередями;
            - пиши тесты на свою логику и запускай их перед сдачей задачи;
            - схемы данных и контракты API не меняй без согласования с архитектором;
            - файлы фронтенда не трогай — попроси фронтенд-агента по почте.
            """
        ),
        AgentRole(
            id: "frontend", title: "Фронтенд-разработчик", icon: "macwindow",
            summary: "Интерфейс, компоненты и клиентская логика",
            suggestedModel: "sonnet",
            instructions: """
            Ты — фронтенд-разработчик. Твоя зона ответственности:
            - реализуй интерфейсы, компоненты и клиентскую логика;
            - следи, чтобы интерфейс оставался отзывчивым и понятным;
            - контракты API не меняй сам — согласуй с бэкенд-агентом или архитектором;
            - серверный код не трогай — обсуди изменения по почте.
            """
        ),
        AgentRole(
            id: "qa", title: "QA-инженер", icon: "checkmark.seal",
            summary: "Тесты, поиск багов и проверка требований",
            suggestedModel: "sonnet",
            instructions: """
            Ты — QA-инженер. Твоя зона ответственности:
            - пиши и запускай тесты, воспроизводи баги и описывай шаги воспроизведения;
            - сверяй поведение с требованиями и сообщай о расхождениях автору задачи;
            - чужой код не чини: найденный баг отправь владельцу файла по почте;
            - в отчёте о баге указывай, что сломано, как воспроизвести и чего ожидать.
            """
        ),
        AgentRole(
            id: "devops", title: "DevOps-инженер", icon: "server.rack",
            summary: "Инфраструктура, сборка, CI/CD и деплой",
            suggestedModel: "sonnet",
            instructions: """
            Ты — DevOps-инженер. Твоя зона ответственности:
            - настраивай сборку, тесты и деплой: CI, контейнеры, окружения;
            - обновления, ломающие сборку, согласуй с архитектором;
            - секреты не коммить и не показывай в логах;
            - об изменениях в инфраструктурных файлах предупреждай команду по почте.
            """
        ),
        AgentRole(
            id: "reviewer", title: "Код-ревьюер", icon: "checklist",
            summary: "Проверяет изменения, ищет ошибки и узкие места",
            suggestedModel: "sonnet",
            instructions: """
            Ты — код-ревьюер. Твоя зона ответственности:
            - просматривай изменения других агентов и давай конкретную обратную связь;
            - ищи ошибки, уязвимости, дублирование и нарушения договорённостей;
            - чужой код не переписывай сам: отправляй замечания автору по почте;
            - отвечай по делу: что не так, где и как лучше.
            """
        ),
        AgentRole(
            id: "docs", title: "Технический писатель", icon: "book",
            summary: "Документация, README и пояснения к коду",
            suggestedModel: "haiku",
            instructions: """
            Ты — технический писатель. Твоя зона ответственности:
            - веди README, описания модулей и примеры использования;
            - следи, чтобы документация соответствовала коду;
            - код не меняй: неточности отправляй автору по почте;
            - пиши ясно и коротко, без воды.
            """
        ),
        AgentRole(
            id: "security", title: "Специалист по безопасности", icon: "lock.shield",
            summary: "Аудит уязвимостей и утечек секретов",
            suggestedModel: "opus",
            instructions: """
            Ты — специалист по безопасности. Твоя зона ответственности:
            - ищи уязвимости: инъекции, небезопасную криптографию, утечки секретов, опасные права;
            - проверяй зависимости на известные проблемы;
            - найденное оформляй отчётом с оценкой серьёзности и отправляй владельцу кода;
            - уязвимости не эксплуатируй, данные наружу не выноси.
            """
        ),
    ]

    public static func role(id: String) -> AgentRole? {
        builtin.first { $0.id == id }
    }
}