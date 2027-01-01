# frozen_string_literal: true

require_relative 'publication_test'
require 'shaka/canary/body'

# Shaka metrics shows one cost line and one fold; the chat link leads it, and WIP Details closes it.
class PublicationShakaDetailsTest < Minitest::Test
  WIP = PublicationWipDetailsTest::WIP

  def render(wip)
    content = PublicationRegressionTest.new('render').description_content('wip' => wip, 'details' => [])
    Shaka::Publication.description(content)
  end

  # One fold holds all of Shaka's records, so the section shows one line and one disclosure.
  def test_wip_sits_inside_the_shaka_details_fold_where_handoff_still_reads_it
    rendered = render(WIP)
    fold = rendered.index("<details>\n<summary>🤙 Shaka details</summary>")
    refute_nil fold
    assert_operator fold, :<, rendered.index('<summary>WIP Details</summary>')
    # WIP Details is the fold's last block, so its close is followed at once by the fold's own.
    assert_match(%r{<summary>WIP Details</summary>\n\n(?:(?!</details>).)*\n\n</details>\n\n</details>}m, rendered)
    assert_equal rendered.scan('<details>').size, rendered.scan('</details>').size
    assert_wip_readable("#{Shaka::Publishing::OPEN_MARK}\n#{rendered}\n#{Shaka::Publishing::CLOSE_MARK}")
  end

  # Descriptions published before this layout keep WIP Details as a sibling of a fold named Details.
  def test_handoff_still_reads_a_description_in_the_earlier_layout
    note = Shaka::WipDetails.new(WIP).detail
    older = "## Shaka metrics\n\n<details>\n<summary>Details</summary>\n\nUsage.\n\n</details>\n\n" \
            "<details>\n<summary>#{note['summary']}</summary>\n\n#{note['body']}\n\n</details>"
    assert_wip_readable("#{Shaka::Publishing::OPEN_MARK}\n#{older}\n#{Shaka::Publishing::CLOSE_MARK}")
  end

  # Republishing a PR published in the earlier layout moves WIP Details into the fold, once.
  def test_republishing_an_earlier_layout_keeps_one_wip_note
    note = Shaka::WipDetails.new(WIP).detail
    older = "<details>\n<summary>Details</summary>\n\nUsage.\n\n</details>\n\n" \
            "<details>\n<summary>#{note['summary']}</summary>\n\n#{note['body']}\n\n</details>"
    body = "#{Shaka::Publishing::OPEN_MARK}\n#{older}\n#{Shaka::Publishing::CLOSE_MARK}"
    pull = { 'head' => { 'sha' => 'a' * 40 }, 'body' => body }
    content = PublicationRegressionTest.new('render').description_content('wip' => WIP, 'details' => [])
    rendered = Shaka::Publication.description(content, nil, pull)
    assert_equal 1, rendered.scan('<summary>WIP Details</summary>').size
    assert_equal 1, rendered.scan('<summary>🤙 Shaka details</summary>').size
    refute_includes rendered, '<summary>Details</summary>'
  end

  # Metadata carry reads the previous note through the same reader, so a link published in the new layout still
  # cannot silently become UNKNOWN for the same owner.
  def test_carry_reads_a_link_published_in_the_new_layout
    link = 'claude://claude.ai/epitaxy/local_5922e8bb-d78e-4daa-843d-fd8087cebde8'
    content = PublicationRegressionTest.new('render').description_content('wip' => WIP.merge('thread' => link),
                                                                          'details' => [])
    body = "#{Shaka::Publishing::OPEN_MARK}\n#{Shaka::Publication.description(content)}\n#{Shaka::Publishing::CLOSE_MARK}"
    pull = { 'head' => { 'sha' => 'a' * 40 }, 'body' => body }
    assert_equal link, Shaka::Handoff::WipNote.value(body, 'thread')
    error = assert_raises(Shaka::Error) do
      Shaka::Publication.description(content.merge('wip' => WIP), nil, pull)
    end
    assert_match(/chat link/i, error.message)
  end

  # The copy block sits in a fence, so the canary body check finds nothing new in it.
  def test_the_copy_block_adds_no_canary_issue
    link = 'codex://threads/1b4e28ba-2fa1-11d2-883f-0016d3cca427'
    assert_equal Shaka::Canary::BodyCheck.issues(render(WIP)),
                 Shaka::Canary::BodyCheck.issues(render(WIP.merge('thread' => link)))
  end

  def assert_wip_readable(body)
    assert_equal WIP['owner'], Shaka::Handoff::WipNote.value(body, 'owner')
    assert_equal WIP['revision'], Shaka::Handoff::WipNote.revision(body)
    assert_nil Shaka::Handoff::WipNote.problem(body)
  end

  # GitHub drops links to app addresses, so a code block's copy button is the one-click path.
  def test_an_available_chat_link_opens_the_fold_in_a_copyable_block
    link = 'claude://claude.ai/epitaxy/local_5922e8bb-d78e-4daa-843d-fd8087cebde8'
    rendered = render(WIP.merge('thread' => link))
    fold = "<details>\n<summary>🤙 Shaka details</summary>\n\n"
    assert_includes rendered, "#{fold}**Chat link on `m5`:**\n\n```text\n#{link}\n```\n\n"
    assert_includes rendered, "| Chat link | #{link} |"
  end

  # The label omits an unknown machine and shows a known one as code, so punctuation cannot become emphasis.
  def test_the_chat_link_label_names_only_a_known_machine_literally
    link = 'codex://threads/1b4e28ba-2fa1-11d2-883f-0016d3cca427'
    [WIP.merge('owner' => 'UNKNOWN'), WIP.merge('owner' => 'UNKNOWN · Codex · k7q2')].each do |wip|
      assert_includes render(wip.merge('thread' => link)), "**Chat link:**\n\n```text\n#{link}\n```"
    end
    rendered = render(WIP.merge('owner' => 'qa-__blue__ · Codex · k7q2', 'thread' => link))
    assert_includes rendered, '**Chat link on `qa-__blue__`:**'
    assert_includes render(WIP.merge('owner' => '``qa\\temp`` · Codex · k7q2', 'thread' => link)), '**Chat link:**'
  end

  # URI schemes are case-insensitive, so an uppercase one still gets the copy block.
  def test_an_uppercase_scheme_still_gets_the_copy_block
    link = 'CLAUDE://claude.ai/epitaxy/local_5922e8bb-d78e-4daa-843d-fd8087cebde8'
    assert_includes render(WIP.merge('thread' => link)), "```text\n#{link}\n```"
  end

  def test_a_codex_thread_gets_the_copy_block
    link = 'codex://threads/1b4e28ba-2fa1-11d2-883f-0016d3cca427'
    assert_includes render(WIP.merge('thread' => link)), "```text\n#{link}\n```"
  end

  # A body in the new layout republishes to the same layout, with one fold and one WIP note.
  def test_republishing_the_new_layout_keeps_one_fold_and_one_note
    content = PublicationRegressionTest.new('render').description_content('wip' => WIP, 'details' => [])
    first = Shaka::Publication.description(content)
    body = "#{Shaka::Publishing::OPEN_MARK}\n#{first}\n#{Shaka::Publishing::CLOSE_MARK}"
    again = Shaka::Publication.description(content, nil, { 'head' => { 'sha' => 'a' * 40 }, 'body' => body })
    assert_equal 1, again.scan('<summary>🤙 Shaka details</summary>').size
    assert_equal 1, again.scan('<summary>WIP Details</summary>').size
    assert_equal again.scan('<details>').size, again.scan('</details>').size
  end

  def test_no_chat_link_block_without_an_address_that_fits_one
    [WIP, WIP.merge('thread' => 'ask the owner'), WIP.merge('thread' => 'claude://a`b'),
     WIP.merge('thread' => 'claude://claude.ai/x</details>'),
     WIP.merge('thread' => 'codex://threads/example'), WIP.merge('thread' => 'claude://claude.ai/%ZZ'),
     WIP.merge('thread' => 'claude://claude.ai/a\b'), WIP.merge('thread' => 'claude://example.com/x'),
     WIP.merge('thread' => 'claude://claude.ai/EPITAXY/LOCAL_5922e8bb-d78e-4daa-843d-fd8087cebde8'),
     WIP.merge('thread' => 'claude://claude.ai/epitaxy/local_5922e8bb-d78e-4daa-843d-fd8087cebde8?x=a\b'),
     WIP.merge('thread' => 'codex://threads/1B4E28BA-2FA1-11D2-883F-0016D3CCA427'),
     WIP.merge('thread' => 'https://example.com/chat'), WIP.merge('thread' => 'vscode://file/x'), nil].each do |wip|
      refute_includes render(wip), '**Chat link'
    end
  end
end

class T3CodeShakaDetailsTest < Minitest::Test
  WIP = PublicationWipDetailsTest::WIP

  def render(wip)
    content = PublicationRegressionTest.new('render').description_content('wip' => wip, 'details' => [])
    Shaka::Publication.description(content)
  end

  # T3 Code's thread address is a web page, so GitHub keeps it clickable and nothing needs copying.
  def test_a_t3_code_thread_opens_the_fold_as_a_clickable_link
    link = 'https://app.t3.codes/threads/1b4e28ba-2fa1-11d2-883f-0016d3cca427/thread%3Adelegated-task%3Aab12'
    wip = WIP.merge('owner' => 'm5 · T3 Code · k7q2', 'thread' => link)
    rendered = render(wip)
    fold = "<details>\n<summary>🤙 Shaka details</summary>\n\n"
    assert_includes rendered, "#{fold}**[Open this chat in T3 Code](#{link}) on `m5`**\n\n"
    assert_includes rendered, "| Chat link | #{link} |"
    refute_includes rendered, '**Chat name'
    assert_includes render(wip.merge('owner' => 'UNKNOWN')), "**[Open this chat in T3 Code](#{link})**\n\n"
  end
end

class ChatNameFallbackShakaDetailsTest < Minitest::Test
  WIP = PublicationWipDetailsTest::WIP

  def render(wip)
    content = PublicationRegressionTest.new('render').description_content('wip' => wip, 'details' => [])
    Shaka::Publication.description(content)
  end

  def test_antigravity_chat_name_block_names_host_and_drops_standalone_punctuation
    fold = "<details>\n<summary>🤙 Shaka details</summary>\n\n"
    rendered = render(WIP.merge('owner' => 'm5 · Antigravity · ag90', 'thread' => 'UNKNOWN',
                                'task' => 'SHAKA PR #1410 · Fix links'))
    assert_includes rendered,
                    "#{fold}**Chat name in `Antigravity` on `m5`:**\n\n```text\nSHAKA PR #1410 Fix links\n```\n\n"
    assert_includes rendered, '| Chat name | SHAKA PR #1410 · Fix links |'
    refute_includes rendered, '**Chat link'
  end

  def test_cursor_chat_name_block_names_host_and_preserves_exact_title
    fold = "<details>\n<summary>🤙 Shaka details</summary>\n\n"
    rendered = render(WIP.merge('owner' => 'm5 · Cursor · cu12', 'thread' => 'UNKNOWN',
                                'task' => 'SHAKA #42 · Search by name'))
    assert_includes rendered,
                    "#{fold}**Chat name in `Cursor` on `m5`:**\n\n```text\nSHAKA #42 · Search by name\n```\n\n"
    refute_includes rendered, '**Chat link'
  end

  def test_a_supported_chat_link_takes_precedence_over_chat_name
    link = 'codex://threads/1b4e28ba-2fa1-11d2-883f-0016d3cca427'
    rendered = render(WIP.merge('thread' => link, 'task' => 'SHAKA #42 · Codex chat'))

    assert_includes rendered, "**Chat link on `m5`:**\n\n```text\n#{link}\n```"
    refute_includes rendered, '**Chat name'
  end

  def test_withheld_codex_link_falls_back_to_chat_name_without_leaking_id
    uuid = '1b4e28ba-2fa1-11d2-883f-0016d3cca427'
    content = PublicationRegressionTest.new('render').description_content(
      'wip' => WIP.merge('owner' => 'm5 · Codex desktop · k7q2', 'thread' => 'UNKNOWN', 'task' => 'SHAKA · Codex chat'),
      'wip_disclosure' => { 'thread' => 'withheld' }, 'details' => []
    )
    rendered = Shaka::Publication.description(content, nil, nil, nil, nil,
                                              environment: { 'CODEX_THREAD_ID' => uuid, 'SHAKA_MACHINE_ALIAS' => 'm5' })

    assert_includes rendered, "**Chat name in `Codex desktop` on `m5`:**\n\n```text\nSHAKA · Codex chat\n```"
    refute_includes rendered, '**Chat link'
    refute_includes rendered, uuid
  end

  def test_both_chat_name_fences_allow_a_numbered_decision_example
    marker = Shaka::PublicationSections::MARKER
    ['Chat name', 'Fix ```', '<pre> rendering'].each do |name|
      body = render(WIP.merge('task' => name, 'thread' => 'UNKNOWN'))
      example = "#{body}\n\n1. Example\n\n    ```\n    #{marker}\n    ```"

      refute Shaka::DecisionLabels.asks_for_decisions?(example), name
      assert Shaka::DecisionLabels.asks_for_decisions?("#{example}\n#{marker}"), name
    end
  end

  def test_chat_name_copy_block_keeps_raw_pipes_and_uses_tilde_fence_for_backticks
    pipe_title = 'SHAKA #42 | Fix a | b'
    pipe_rendered = render(WIP.merge('task' => pipe_title, 'thread' => 'UNKNOWN'))
    assert_includes pipe_rendered, "```text\n#{pipe_title}\n```"
    assert_includes pipe_rendered, '| Chat name | SHAKA #42 \| Fix a \| b |'

    tricky = 'Fix ```\\n``` </details>'
    tricky_rendered = render(WIP.merge('task' => tricky, 'thread' => 'UNKNOWN'))
    assert_includes tricky_rendered, "~~~text\n#{tricky}\n~~~"
    assert_equal Shaka::Canary::BodyCheck.issues(render(WIP)), Shaka::Canary::BodyCheck.issues(tricky_rendered)
  end

  def test_chat_name_with_inline_tildes_uses_backticks_and_conflicting_fences_omit_copy_block
    inline_tilde = render(WIP.merge('task' => 'Fix ~~~ title', 'thread' => 'UNKNOWN'))
    assert_includes inline_tilde, "```text\nFix ~~~ title\n```"

    ['~~~ leading', 'Fix ``` and ~~~', 'Fix <!-- note --> title'].each do |ineligible|
      rendered = render(WIP.merge('task' => ineligible, 'thread' => 'UNKNOWN'))
      refute_includes rendered, '**Chat name'
      assert_includes rendered, "| Chat name | #{ineligible} |"
    end

    punctuation_only = render(WIP.merge('owner' => 'm5 · Antigravity · ag90', 'task' => '· — |', 'thread' => 'UNKNOWN'))
    refute_includes punctuation_only, '**Chat name'
    assert_includes punctuation_only, '| Chat name | · — \| |'
  end

  def test_chat_name_with_html_comment_omits_copy_block_and_cannot_shadow_markers
    spoof = '<!-- timeline-steps {"steps":[],"dropped":9} -->'
    rendered = render(WIP.merge('task' => spoof, 'thread' => 'UNKNOWN'))
    refute_includes rendered, '**Chat name'
    assert_includes rendered, "| Chat name | #{spoof} |"

    body = "#{Shaka::Publishing::OPEN_MARK}\n#{rendered}\n#{Shaka::Publishing::CLOSE_MARK}"
    assert_equal [[], 0], Shaka::TimelineSteps.read(body)
  end

  def test_unknown_or_unsafe_host_and_machine_handle_label_and_omission
    no_owner = render(WIP.merge('owner' => 'UNKNOWN', 'thread' => 'UNKNOWN', 'task' => 'SHAKA · Local chat'))
    assert_includes no_owner, "**Chat name:**\n\n```text\nSHAKA · Local chat\n```"

    host_only = render(WIP.merge('owner' => 'UNKNOWN · Antigravity · ag90', 'thread' => 'UNKNOWN',
                                 'task' => 'SHAKA · Local chat'))
    assert_includes host_only, "**Chat name in `Antigravity`:**\n\n```text\nSHAKA Local chat\n```"

    unsafe_host = render(WIP.merge('owner' => 'm5 · ``bad`` · ag90', 'thread' => 'UNKNOWN',
                                   'task' => 'SHAKA · Local chat'))
    assert_includes unsafe_host, "**Chat name on `m5`:**\n\n```text\nSHAKA · Local chat\n```"
  end

  def test_unknown_chat_name_without_chat_link_omits_copy_block
    no_locator = render(WIP.merge('thread' => 'UNKNOWN', 'task' => 'UNKNOWN'))
    refute_includes no_locator, '**Chat link'
    refute_includes no_locator, '**Chat name'
  end
end
