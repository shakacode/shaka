# frozen_string_literal: true

require 'open3'

# On macOS, /usr/bin/git is Apple's launcher: every call looks up the active developer tools, then
# starts the real Git from them. The suite runs Git tens of thousands of times, so test_helper puts
# those tools directly before /usr/bin on PATH. They are the programs the launchers there would start,
# and anything earlier on PATH, such as Homebrew's Git or a test's fake, still wins.
module AppleGitPath
  LAUNCHERS = '/usr/bin'

  module_function

  # Returns PATH unchanged when Git is not Apple's launcher or its real location is unknown.
  def resolve(path, git:, locate: method(:locate))
    return path unless git == File.join(LAUNCHERS, 'git')

    tools = File.dirname(locate.call.to_s)
    return path unless File.absolute_path?(tools) && File.executable?(File.join(tools, 'git'))

    path.split(File::PATH_SEPARATOR, -1).flat_map { |dir| dir == LAUNCHERS ? [tools, dir] : [dir] }
        .join(File::PATH_SEPARATOR)
  end

  def locate
    output, status = Open3.capture2('/usr/bin/xcrun', '--find', 'git', err: File::NULL)
    output.strip if status.success?
  rescue SystemCallError
    nil
  end
end
