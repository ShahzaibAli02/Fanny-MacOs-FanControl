//
//  main.swift
//  Fan Control Helper CLI (setuid root after "Authorize")
//
//  stdout is a protocol channel (CLAUDE.md invariant 6): one JSON line for `get`, one
//  SUCCESS:/ERROR: line for `set` and `reset`. Diagnostics go to stderr.
//

import Foundation

func printHelp() {
    print("""
    SMC Fan Control Helper CLI
    Usage:
      smc-helper get
      smc-helper set <fanId> <mode> [<speed>]   (mode: 0 = auto, 1 = manual; speed in RPM)
      smc-helper reset
    """)
}

func finish(_ outcome: SMCService.Outcome) -> Never {
    print(outcome.message)
    exit(outcome.succeeded ? 0 : 1)
}

func main() {
    let args = CommandLine.arguments
    guard args.count > 1 else {
        printHelp()
        return
    }

    switch args[1].lowercased() {
    case "get":
        if let data = try? JSONEncoder().encode(SMCService.status()),
           let json = String(data: data, encoding: .utf8) {
            print(json)
        } else {
            print("{}")
        }
    case "set":
        guard args.count >= 4 else {
            print("ERROR: Missing arguments for 'set'")
            exit(1)
        }
        guard let fanId = Int(args[2]), let mode = Int(args[3]) else {
            print("ERROR: Invalid fanId or mode")
            exit(1)
        }
        let speed: Int?
        if args.count > 4 {
            guard let parsed = Int(args[4]) else {
                print("ERROR: Invalid speed")
                exit(1)
            }
            speed = parsed
        } else {
            speed = nil
        }
        finish(SMCService.setFan(fanId, mode: mode, rpm: speed))
    case "reset":
        finish(SMCService.reset())
    default:
        print("ERROR: Unknown command '\(args[1])'")
        exit(1)
    }
}

main()
