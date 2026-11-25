import Foundation

@main
enum SafariWriterCLI {
    private static let usage = """
        usage: SafariWriter list <plist>
               SafariWriter preview <plist> <scope-uuid> <operations.json>
               SafariWriter apply <plist> <scope-uuid> <operations.json> <backup-directory> <expected-plist>
        """

    static func main() {
        do {
            let args = CommandLine.arguments
            switch args.dropFirst().first {
            case "list" where args.count == 3:
                let snapshot = try SafariWriter(url: URL(fileURLWithPath: args[2])).read()
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                FileHandle.standardOutput.write(try encoder.encode(snapshot.tree.nodes))
                print()
            case "preview" where args.count == 5, "apply" where args.count == 7:
                let writer = SafariWriter(url: URL(fileURLWithPath: args[2]))
                let data = try Data(contentsOf: URL(fileURLWithPath: args[4]))
                let operations = try JSONDecoder().decode([SafariWriteOperation].self, from: data)
                let expected = args[1] == "apply" ? SafariWriter(url: URL(fileURLWithPath: args[6])) : writer
                let plan = try SafariWriter.plan(operations, in: [args[3]], from: expected.read())
                if args[1] == "apply", let backup = try writer.apply(plan, backupIn: URL(fileURLWithPath: args[5])) {
                    print("Backup: \(backup.path)")
                }
                print("Changes: \(plan.hasChanges)")
                print("New iCloud change tokens: \(plan.changeTokens.count)")
                for token in plan.changeTokens { print(token) }
            default:
                FileHandle.standardError.write(Data((usage + "\n").utf8))
                exit(2)
            }
        } catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            exit(1)
        }
    }
}
