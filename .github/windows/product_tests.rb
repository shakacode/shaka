# frozen_string_literal: true

# The test files the product exercise runs, each as its own record, in groups that can run side by side.
module WindowsProductTests
  START = %w[test/windows_helper_start_test.rb test/windows_command_start_test.rb
             test/evidence_windows_check_test.rb test/evidence_streaming_test.rb
             test/update_check_path_test.rb].freeze
  REVIEW = %w[test/windows_local_review_test.rb test/windows_review_lookup_test.rb
              test/doctor_windows_stop_test.rb test/windows_check_pipes_test.rb].freeze
  # The startup hook the installer writes to agent settings.
  SESSION_HOOK = %w[test/session_hook_windows_test.rb test/session_hook_ownership_test.rb
                    test/install_session_hook_test.rb].freeze
  # An update of a checkout cloned with the installer's options, whose staged revision must keep stored line endings.
  UPDATE = %w[test/antigravity_install_update_test.rb].freeze
  # install --repair runs its steps on this PATH, which has no sh. test/install_repair_test.rb stays out:
  # there the installer it starts fails on --update and on --take-over (actions run 50526417400).
  REPAIR = %w[test/install_repair_without_shell_test.rb test/install_repair_step_test.rb].freeze
  GROUPS = {
    'start-tests' => START,
    'review-tests' => REVIEW,
    'install-tests' => SESSION_HOOK,
    'update-tests' => UPDATE,
    'repair-tests' => REPAIR,
    'antigravity-tests' => %w[test/antigravity_install_test.rb].freeze
  }.freeze

  # One record per file, so a failing file does not hide the others' counts.
  def start_tests(group)
    GROUPS.fetch(group).each { |file| record("start test #{File.basename(file)}") { start_test(file) } }
    self
  end

  private

  # A missing file fails its record instead of passing with fewer tests.
  def start_test(file)
    raise "missing test file: #{file}" unless File.file?(File.join(root, file))

    ruby_tests(file)
  end
end
