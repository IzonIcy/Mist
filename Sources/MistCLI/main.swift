import Foundation
import MistCore

// The `mist` command. It sends one line to the running app and prints the reply,
// which is why every verb it accepts is the same verb the socket parses.
//
// Exit codes follow the reply so a shell script can branch on them: 0 when the
// app said ok, 1 when it refused, 2 for a bad invocation.

let line = CommandLine.arguments.dropFirst().joined(separator: " ")
guard !line.isEmpty else {
    FileHandle.standardError.write(Data("""
    usage: mist <command>

      focus left|right|up|down
      split
      resize left|right|up|down [points]
      float toggle
      workspace focus <id>
      workspace move <id>
      query
      reload

    """.utf8))
    exit(2)
}

do {
    let reply = try MistSocketClient.send(line)
    print(reply)
    let ok = (try? JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any])??["ok"] as? Bool
    exit(ok == true ? 0 : 1)
} catch {
    FileHandle.standardError.write(Data("mist: \(error)\n".utf8))
    exit(1)
}
