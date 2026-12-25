import CoreFoundation
import Foundation

/// 无状态。每个请求都使用手机当前授权的设置，握手和客户端元数据不授予权限。
enum LocalMCPProtocol {
    enum Reply { case json(Data), accepted }

    static let maxBodyBytes = 32 * 1024
    static let supportedVersions = ["2026-07-28", "2025-11-25", "2025-06-18", "2025-03-26"]
    private typealias Object = [String: Any]
    private static let serverInfo = ["name": "kejiance", "version": "1.0"]
    private static let instructions = "仅处理手机已授权的偏好设置和空课表模板。提议须由用户在课间册确认后才生效。"

    static func respond(
        to data: Data, settings: [String: MCPSettingValue], writable: Bool,
        propose: ([String: MCPSettingValue]) throws -> String
    ) -> Reply {
        guard data.count <= maxBodyBytes else { return error(-32600, "Request too large") }
        guard !data.contains(0), String(data: data, encoding: .utf8) != nil,
              let json = try? MCPJSON.parse(data)
        else { return error(-32700, "Parse error") }
        guard let request = json as? Object, request["id"].map(isValidID) ?? true
        else { return error(-32600, "Invalid Request") }
        guard request["jsonrpc"] as? String == "2.0",
              let method = request["method"] as? String, !method.isEmpty,
              request["result"] == nil, request["error"] == nil
        else { return error(-32600, "Invalid Request", id: request["id"]) }
        // 通知没有回复，也不能以省略 id 的方式触发写入提议。
        guard let id = request["id"] else { return .accepted }
        var invalid: Reply { error(-32602, "Invalid params", id: id) }
        guard let params = (request["params"] ?? Object()) as? Object,
              let meta = (params["_meta"] ?? Object()) as? Object else { return invalid }
        let versionKey = "io.modelcontextprotocol/protocolVersion"
        let capabilitiesKey = "io.modelcontextprotocol/clientCapabilities"
        let modern = method == "server/discover" || meta[versionKey] != nil || meta[capabilitiesKey] != nil
        if modern {
            guard let version = meta[versionKey] as? String, meta[capabilitiesKey] is Object else { return invalid }
            guard version == supportedVersions.first else {
                return error(-32022, "Unsupported protocol version", id: id,
                             data: ["supported": supportedVersions, "requested": version])
            }
        }

        func success(_ value: Object) -> Reply {
            var result = value
            if modern {
                result["resultType"] = "complete"
                result["_meta"] = ["io.modelcontextprotocol/serverInfo": serverInfo]
                if method == "server/discover" || method == "tools/list" {
                    result["cacheScope"] = "private"
                    result["ttlMs"] = 0
                }
            }
            return encode(["jsonrpc": "2.0", "id": id, "result": result])
        }

        let available = settings.filter { $0.value.isValid(for: $0.key) }
        let capabilities = ["tools": ["listChanged": false]]
        switch method {
        case "initialize" where !modern:
            guard let version = params["protocolVersion"] as? String, !version.isEmpty,
                  params["capabilities"] is Object, let client = params["clientInfo"] as? Object,
                  client["name"] is String, client["version"] is String else { return invalid }
            let legacy = supportedVersions.dropFirst()
            return success(["protocolVersion": legacy.contains(version) ? version : "2025-11-25",
                            "serverInfo": serverInfo, "capabilities": capabilities, "instructions": instructions])
        case "server/discover":
            return success(["supportedVersions": supportedVersions, "capabilities": capabilities,
                            "instructions": instructions])
        case "ping":
            return success([:])
        case "tools/list":
            guard params["cursor"] == nil else { return invalid }
            return success(["tools": tools(keys: Set(available.keys), writable: writable)])
        case "tools/call":
            guard params.keys.allSatisfy({ ["name", "arguments", "_meta"].contains($0) }),
                  let name = params["name"] as? String,
                  let arguments = (params["arguments"] ?? Object()) as? Object else { return invalid }
            func output(_ text: String, failed: Bool = false) -> Reply {
                success(["content": [["type": "text", "text": text]], "isError": failed])
            }
            switch name {
            case "read_settings" where !available.isEmpty:
                guard arguments.isEmpty else { return output("读取设置无需参数。", failed: true) }
                let encoder = JSONEncoder()
                encoder.outputFormatting = .sortedKeys
                guard let bytes = try? encoder.encode(available),
                      let object = try? JSONSerialization.jsonObject(with: bytes)
                else { return error(-32603, "Internal error", id: id) }
                return success(["content": [["type": "text", "text": String(decoding: bytes, as: UTF8.self)]],
                                "structuredContent": object, "isError": false])
            case "propose_settings" where writable && !available.isEmpty:
                guard !arguments.isEmpty, arguments.keys.allSatisfy({ available[$0] != nil }),
                      let bytes = try? JSONSerialization.data(withJSONObject: arguments),
                      let values = try? JSONDecoder().decode([String: MCPSettingValue].self, from: bytes),
                      values.allSatisfy({ $0.value.isValid(for: $0.key) })
                else { return output("请仅提交已授权的设置，并按工具参数说明填写有效值。", failed: true) }
                let changes = values.filter { available[$0.key] != $0.value }
                let message: String
                do {
                    message = changes.isEmpty ? "建议和当前设置相同，无需修改。" : try propose(changes)
                } catch {
                    return output((error as? LocalizedError)?.errorDescription ?? "无法创建提议，请在手机上检查授权。", failed: true)
                }
                let proposal: Object = ["status": changes.isEmpty ? "unchanged" : "needs_review",
                                        "applied": false, "changes": arguments.filter { changes[$0.key] != nil }]
                return success(["content": [["type": "text", "text": message]],
                                "structuredContent": proposal, "isError": false])
            case "get_template":
                guard arguments.count == 1, let role = arguments["role"] as? String,
                      let audience = ScheduleTemplate.Audience(rawValue: role)
                else { return output("请指定 role 为 student 或 teacher。", failed: true) }
                let columns = ScheduleTemplate.header(for: audience)
                let header = columns.joined(separator: "\t")
                let optional = audience == .teacher ? "校区、教学任务编号" : "教师、地点"
                let help = ["保留表头，每行一条安排，列间用制表符。", "星期填周一至周日，节次填数字，周次如 1-16。",
                            "\(optional)可留空。", "填好后在课间册预览并确认导入。"]
                let template: Object = ["role": role, "tsvHeader": header, "csvHeader": columns.joined(separator: ","),
                                        "instructions": help]
                return success(["content": [["type": "text", "text": header], ["type": "text", "text": help.joined()]],
                                "structuredContent": template, "isError": false])
            default:
                return error(-32602, "Unknown tool", id: id)
            }
        default:
            return error(-32601, "Method not found", id: id)
        }
    }

    private static func tools(keys: Set<String>, writable: Bool) -> [Object] {
        func tool(_ name: String, _ description: String, _ properties: Object, required: [String] = []) -> Object {
            let readOnly = name != "propose_settings"
            var schema: Object = ["type": "object", "properties": properties, "additionalProperties": false]
            if !readOnly { schema["minProperties"] = 1 }
            if !required.isEmpty { schema["required"] = required }
            return ["name": name, "description": description, "inputSchema": schema,
                    "annotations": ["readOnlyHint": readOnly, "destructiveHint": false, "openWorldHint": false]]
        }
        var result = [tool("get_template", "返回学生或教师课表的空 TSV 表头与填法。",
                           ["role": ["type": "string", "enum": ["student", "teacher"]]], required: ["role"])]
        guard !keys.isEmpty else { return result }
        result.append(tool("read_settings", "读取手机已授权的偏好设置。", [:]))
        if writable {
            let fields: [String: Object] = [
                "appearance": ["type": "string", "enum": ["system", "light", "dark"], "description": "外观，跟随系统、浅色或深色"],
                "weekDays": ["type": "integer", "enum": [5, 7], "description": "周课表显示天数"],
                "weekLayout": ["type": "string", "enum": ["grid", "list"], "description": "周课表布局，网格或列表"],
                "courseColors": ["type": "boolean", "description": "课程配色"],
                "reminderMinutes": ["type": "integer", "enum": [5, 10, 15, 30], "description": "课前提醒提前分钟数，不改变提醒开关"],
                "endReminderMinutes": ["type": "integer", "enum": [0, 1, 3, 5], "description": "下课提醒提前分钟数，0 表示下课时，不改变提醒开关"]
            ]
            result.append(tool("propose_settings", "提出设置修改，等待用户在手机上确认。", fields.filter { keys.contains($0.key) }))
        }
        return result
    }

    static func isValidID(_ id: Any) -> Bool {
        if id is String { return true }
        guard let n = id as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
        return Int(n.stringValue) != nil
    }

    private static func error(_ code: Int, _ message: String, id: Any? = nil, data: Object? = nil) -> Reply {
        var body: Object = ["code": code, "message": message]
        body["data"] = data
        var response: Object = ["jsonrpc": "2.0", "error": body]
        response["id"] = id
        return encode(response)
    }

    private static func encode(_ value: Object) -> Reply {
        guard let bytes = try? JSONSerialization.data(withJSONObject: value, options: .sortedKeys) else {
            return .json(Data(#"{"jsonrpc":"2.0","error":{"code":-32603,"message":"Internal error"}}"#.utf8))
        }
        return .json(bytes)
    }
}
