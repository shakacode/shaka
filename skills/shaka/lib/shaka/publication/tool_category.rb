# frozen_string_literal: true

require_relative 'shell_lines'

module Shaka
  # Names the fixed category a tool call's time counts under in a pull request's agent time. A shell
  # call is classed by the programs its command lines run, never by text in their arguments, so
  # reading a test file or a commit message that names a linter is not counted as validation.
  module ToolCategory
    SHELL_TOOLS = %w[Bash exec exec_command shell local_shell run_command].freeze
    NAMED = { 'files' => %w[Read Edit Write MultiEdit Grep Glob NotebookEdit apply_patch view_image
                            read_file edit_file write_file view_file view_file_outline view_code_item
                            write_to_file replace_file_content multi_replace_file_content
                            grep_search find_by_name list_dir],
              'waiting' => %w[AskUserQuestion request_user_input ask_question],
              'subagents' => %w[Agent Task spawn_agent invoke_subagent swarm manage_subagents
                                define_subagent send_message run_workflow],
              'browser_mcp' => %w[browser browser_subagent call_mcp_tool list_resources read_resource] }.freeze
    # When a call runs several command lines, the first category in this order names it.
    PRIORITY = %w[validation review helper git_github].freeze
    VALIDATION = %w[rubocop standardrb rspec pytest jest vitest eslint stylelint phpunit run-tests validate
                    validate-local].freeze
    # Tools whose `test` subcommand runs the tests: `go test`, `cargo test`.
    TEST_RUNNERS = %w[rake go cargo make mix dotnet].freeze
    # Package managers whose `test` and `lint` scripts validate: `npm run lint`, `yarn test:unit`, `pnpm lint`.
    PACKAGE_MANAGERS = %w[npm yarn pnpm bun].freeze
    VALIDATION_SCRIPT = /\A(?:test|lint)(?:[:._-].*)?\z/
    # Options whose value comes before the script; `-w` takes a workspace in npm but none in pnpm.
    PACKAGE_VALUED = { 'npm' => %w[--prefix -C --workspace -w --loglevel],
                       'yarn' => %w[--cwd --include --exclude --from --jobs -j],
                       'pnpm' => %w[--filter -F --dir -C], 'bun' => %w[--cwd --filter -F] }.freeze
    # Words that run the command after them: `bundle exec rubocop` runs rubocop.
    WRAPPERS = %w[env time nice command exec nohup].freeze
    # `timeout` runs the command after its duration, whatever options come first.
    TIMEOUT_VALUED = %w[-k -s --kill-after --signal].freeze
    SHELLS = %w[bash sh zsh].freeze
    ASSIGNMENT = /\A\w+=/
    # A program named by a variable, such as `$H`, which holds the helper's path; `$(...)` is not one.
    VARIABLE = /\A\$\{?[A-Za-z_]\w*\}?\z/

    module_function

    def call(name, command)
      return 'browser_mcp' if name.start_with?('mcp_')

      NAMED.find { |_category, names| names.include?(name) }&.first || shell_category(name, command)
    end

    # A command given as a word list, as Codex records one, is a single argument vector already.
    def shell_category(name, command)
      return 'other_tools' unless SHELL_TOOLS.include?(name)

      found = argvs(name, command).flat_map { |argv| categories(argv) }
      PRIORITY.find { |category| found.include?(category) } || 'shell'
    end

    def argvs(name, command)
      return [command.map(&:to_s)] if command.is_a?(Array)

      ShellLines.lines(name, command.to_s).map { |line| ShellLines.words(line) }
    end

    # The categories one command line runs; `bash -c "..."` runs each line of its script.
    def categories(argv, depth = 0)
      argv = unwrap(argv)
      return [line_category(argv)].compact unless shell_script?(argv) && depth < 3

      ShellLines.lines('Bash', script(argv)).flat_map { |line| categories(ShellLines.words(line), depth + 1) }
    end

    # The category of one command line from the program it runs, or nil for any other program.
    def line_category(words)
      program = File.basename(words.first.to_s)
      return 'git_github' if %w[git gh].include?(program)
      return helper_category(words.drop(1)) if program == 'shaka' || words.first.to_s.match?(VARIABLE)

      'validation' if validation?(program, words.drop(1))
    end

    # Drops variable assignments and wrappers with their options to reach the program that runs.
    def unwrap(words)
      words = words.drop_while { |word| word.match?(ASSIGNMENT) }
      inner = wrapped(words.first.to_s, words)
      inner ? unwrap(inner) : words
    end

    # The words after a wrapper and its options, or nil when the first word is no wrapper.
    def wrapped(first, words)
      return words.drop(2) if first == 'bundle' && words[1] == 'exec'
      return after_duration(words.drop(1)) if first == 'timeout'

      words.drop(1).drop_while { |word| word.start_with?('-') || word.match?(/\A\d+\z/) } if WRAPPERS.include?(first)
    end

    # Skips timeout's options, with the values `-k`, `-s`, `--kill-after`, and `--signal` take, then
    # its duration.
    def after_duration(words)
      return words.drop(1) unless words.first.to_s.start_with?('-')

      after_duration(words.drop(TIMEOUT_VALUED.include?(words.first) ? 2 : 1))
    end

    # `bash -lc SCRIPT NAME ARGS` runs SCRIPT, the word after the option that holds `c`.
    def shell_script?(words) = SHELLS.include?(words.first.to_s) && !script(words).nil?

    def script(words)
      at = words.index { |word| word.match?(/\A-[a-z]*c[a-z]*\z/) }
      words[at + 1] if at
    end

    # A `shaka` command, or one run through a variable holding its path, is the helper unless it ran a check.
    def helper_category(arguments)
      operation = arguments.first(2).join(' ')
      return 'validation' if operation == 'evidence run'

      ['review run', 'post-implementation run'].include?(operation) ? 'review' : 'helper'
    end

    def validation?(program, arguments)
      return true if VALIDATION.include?(program)
      return validation_script?(package_script(program, arguments).to_s) if PACKAGE_MANAGERS.include?(program)
      return arguments.include?('test') if TEST_RUNNERS.include?(program)

      program == 'ruby' && arguments.any? do |word|
        word.end_with?('_test.rb') || VALIDATION.include?(File.basename(word))
      end
    end

    # A `test` or `lint` script, or a validation tool the package manager runs, as in `pnpm vitest`.
    def validation_script?(script) = VALIDATION_SCRIPT.match?(script) || VALIDATION.include?(script)

    # The script a package manager runs: the word after a leading `run`, or the first word, which npm runs only for
    # `test`. `yarn workspace NAME` and `yarn workspaces foreach` come before it.
    def package_script(program, arguments)
      words = positional(arguments, PACKAGE_VALUED.fetch(program))
      words = words.drop(2) if program == 'yarn' && %w[workspace workspaces].include?(words.first)
      first, second = words
      return second if %w[run run-script].include?(first)

      first if program != 'npm' || first == 'test'
    end

    # The first four words that are neither options nor option values, enough for `yarn workspace NAME run SCRIPT`.
    # The scan stops there, so a command with thousands of file arguments costs no more.
    def positional(words, valued)
      found = []
      skip = false
      words.each do |word|
        break if found.size == 4

        if skip then skip = false
        elsif word.start_with?('-') then skip = valued.include?(word)
        else found << word
        end
      end
      found
    end
  end
end
