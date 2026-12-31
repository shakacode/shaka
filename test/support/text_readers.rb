# frozen_string_literal: true

class ChangedTests
  # Text files few tests read, and the tests that read them. Tests reach these files through library
  # code, globs, Git history, and copies of the skill, so their own files often do not name them. The
  # lists come from running each test file on its own and recording the tracked files read, then from
  # committing broken, added, and deleted files and adding the tests that failed. Nothing updates them:
  # add a test here when it starts reading one of these files, or checking that one exists. Hosted
  # validate runs the full suite, so it catches a reader the lists lack.
  module TextReaders
    # Other files in config/ stay out: most tests load the defaults, and many load the review prompts.
    SKILL_TEXT = %r{\Askills/shaka/(?:SKILL\.md|references/[^/]+\.md|
                    config/(?:workflow|enforcement|help-topics)\.yml)\z}x
    # Tests whose own files name this folder are selected too, so SKILL_READERS leaves them out.
    REFERENCES_FOLDER = %r{references['"/]}
    # Ruby files stay out, so they are traced like any other.
    AGENTS_TEXT = %r{\A\.agents/(?!.*\.rb\z)}
    # No test reads these. Fixtures are different: tests copy them whole.
    EVALUATION_NOTES = %r{\Aeval/(?!fixtures/).*\.md\z}

    # Both workflows run the base classifier. Include tests that load a workflow through a fixture.
    VALIDATION_FILES = %w[.github/workflows/windows.yml .github/workflows/validate.yml bin/docs-only-change].freeze
    VALIDATION_READERS = %r{\.github/workflows|windows\.yml|validate\.yml|docs-only-change}

    SKILL_READERS = %w[
      antigravity_plugin antigravity_retired_checkout antigravity_work companions_command
      companions_front_matter companions_points companions_project_skills enforcement help
      install_bad_metadata install_edge_cases install_managed install_metadata_symlink install_recovery
      install_reference_links install_scenarios install_status_names install_workflow installer_old_ruby
      local_review_exclusions official_ruby opencode_work package_consumer_seam package_release_install
      private_checkpoint_settings ruby_launcher startup_notice_reminders update_check_after_install
      windows_helper_start work workflow
    ].map { "test/#{it}_test.rb" }.freeze
    AGENTS_READERS = %w[
      agent_commands call_log call_log_tags claim claim_ad_hoc claim_tracker cli
      cli_description_review_totals cli_description_risk docs_audiences doctor doctor_access
      doctor_antigravity_dedup doctor_antigravity_plugins doctor_brief doctor_brief_settings_missing
      doctor_cli doctor_companion_skills doctor_companion_skills_faults doctor_install_state
      doctor_inventory doctor_merge_queue doctor_usage evaluation_checkpoint_message finish_command
      git_template_fixture install_edge_cases instruction_growth pr_watch_auto release_preflight
      release_preflight_integrity release_preflight_native release_prepare release_prepare_candidate
      repository_config repository_config_branches repository_configuration_example
      repository_configuration_example_coverage sandbox_diagnostics skill t3_code_host validate_local
      validate_workflow
    ].map { "test/#{it}_test.rb" }.freeze

    # The tests that read PATH, or nil when no list covers it. The block returns the tests that match a pattern.
    def self.for(status, path)
      case path
      when *VALIDATION_FILES
        yield(VALIDATION_READERS).then { it unless it.empty? } if status == 'M'
      when SKILL_TEXT then SKILL_READERS | yield(REFERENCES_FOLDER)
      when AGENTS_TEXT then AGENTS_READERS
      when EVALUATION_NOTES then []
      end
    end
  end
end
