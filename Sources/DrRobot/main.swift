import Foundation
import DrRobotCore

// `watch` never returns; the other commands return an exit code.
let cli = Cli()
let code: Int32 = await cli.run(arguments: Array(CommandLine.arguments.dropFirst()))
exit(code)
