require('spec.helpers')
local diff = require('diffs.diff')

describe('diff', function()
  describe('extract_change_groups', function()
    it('returns empty for all context lines', function()
      local groups = diff.extract_change_groups({ ' line1', ' line2', ' line3' })
      assert.are.equal(0, #groups)
    end)

    it('returns empty for pure additions', function()
      local groups = diff.extract_change_groups({ '+line1', '+line2' })
      assert.are.equal(0, #groups)
    end)

    it('returns empty for pure deletions', function()
      local groups = diff.extract_change_groups({ '-line1', '-line2' })
      assert.are.equal(0, #groups)
    end)

    it('extracts single change group', function()
      local groups = diff.extract_change_groups({
        ' context',
        '-old line',
        '+new line',
        ' context',
      })
      assert.are.equal(1, #groups)
      assert.are.equal(1, #groups[1].del_lines)
      assert.are.equal(1, #groups[1].add_lines)
      assert.are.equal('old line', groups[1].del_lines[1].text)
      assert.are.equal('new line', groups[1].add_lines[1].text)
    end)

    it('extracts multiple change groups separated by context', function()
      local groups = diff.extract_change_groups({
        '-old1',
        '+new1',
        ' context',
        '-old2',
        '+new2',
      })
      assert.are.equal(2, #groups)
      assert.are.equal('old1', groups[1].del_lines[1].text)
      assert.are.equal('new1', groups[1].add_lines[1].text)
      assert.are.equal('old2', groups[2].del_lines[1].text)
      assert.are.equal('new2', groups[2].add_lines[1].text)
    end)

    it('tracks correct line indices', function()
      local groups = diff.extract_change_groups({
        ' context',
        '-deleted',
        '+added',
      })
      assert.are.equal(2, groups[1].del_lines[1].idx)
      assert.are.equal(3, groups[1].add_lines[1].idx)
    end)

    it('handles multiple del lines followed by multiple add lines', function()
      local groups = diff.extract_change_groups({
        '-del1',
        '-del2',
        '+add1',
        '+add2',
        '+add3',
      })
      assert.are.equal(1, #groups)
      assert.are.equal(2, #groups[1].del_lines)
      assert.are.equal(3, #groups[1].add_lines)
    end)
  end)

  describe('compute_intra_hunks', function()
    it('returns nil for all-addition hunks', function()
      local result = diff.compute_intra_hunks({ '+line1', '+line2' })
      assert.is_nil(result)
    end)

    it('returns nil for all-deletion hunks', function()
      local result = diff.compute_intra_hunks({ '-line1', '-line2' })
      assert.is_nil(result)
    end)

    it('returns nil for context-only hunks', function()
      local result = diff.compute_intra_hunks({ ' line1', ' line2' })
      assert.is_nil(result)
    end)

    it('identifies correct byte offsets for word change', function()
      local result = diff.compute_intra_hunks({
        '-local x = 1',
        '+local x = 2',
      })
      assert.is_not_nil(result)

      assert.are.equal(1, #result.del_spans)
      assert.are.equal(1, #result.add_spans)
      local del_span = result.del_spans[1]
      local add_span = result.add_spans[1]
      local del_text = ('local x = 1'):sub(del_span.col_start, del_span.col_end - 1)
      local add_text = ('local x = 2'):sub(add_span.col_start, add_span.col_end - 1)
      assert.are.equal('1', del_text)
      assert.are.equal('2', add_text)
    end)

    it('handles multiple change groups separated by context', function()
      local result = diff.compute_intra_hunks({
        '-local a = 1',
        '+local a = 2',
        ' local b = 3',
        '-local c = 4',
        '+local c = 5',
      })
      assert.is_not_nil(result)
      assert.is_true(#result.del_spans >= 2)
      assert.is_true(#result.add_spans >= 2)
    end)

    it('handles uneven line counts (2 old, 1 new)', function()
      local result = diff.compute_intra_hunks({
        '-line one',
        '-line two',
        '+line combined',
      })
      assert.is_not_nil(result)
    end)

    it('handles multi-byte UTF-8 content', function()
      local result = diff.compute_intra_hunks({
        '-local x = "héllo"',
        '+local x = "wörld"',
      })
      assert.is_not_nil(result)
      assert.is_true(#result.del_spans > 0)
      assert.is_true(#result.add_spans > 0)
    end)

    it('returns nil when del and add are identical', function()
      local result = diff.compute_intra_hunks({
        '-local x = 1',
        '+local x = 1',
      })
      assert.is_nil(result)
    end)
  end)

  describe('diff API results', function()
    local original_diff

    before_each(function()
      original_diff = vim.text.diff
    end)

    after_each(function()
      vim.text.diff = original_diff
    end)

    it('ignores diff errors', function()
      vim.text.diff = function()
        error('Cannot compute the diff')
      end
      assert.is_nil(diff.compute_intra_hunks({ '-hello', '+hallo' }))
    end)
  end)

  describe('compute_intra_hunks inline granularity', function()
    local saved

    before_each(function()
      saved = vim.o.diffopt
    end)

    after_each(function()
      vim.o.diffopt = saved
    end)

    --- Spans of the added line, rendered as the text they cover.
    ---@param lines string[]
    ---@return string[]
    local function add_texts(lines)
      local result = diff.compute_intra_hunks(lines)
      if not result then
        return {}
      end
      local out = {}
      for _, span in ipairs(result.add_spans) do
        out[#out + 1] = lines[span.line]:sub(1 + span.col_start, span.col_end)
      end
      table.sort(out)
      return out
    end

    local changed = { '-local foo_bar = 1 + qux', '+local foo_baz = 2 + qux' }

    it('skips intra-line work entirely on inline:none', function()
      vim.o.diffopt = 'internal,filler,inline:none'
      assert.is_nil(diff.compute_intra_hunks(changed))
    end)

    it('spans first to last difference on inline:simple', function()
      vim.o.diffopt = 'internal,filler,inline:simple'
      assert.are.same({ 'z = 2' }, add_texts(changed))
    end)

    it('spans each differing run on inline:char', function()
      vim.o.diffopt = 'internal,filler,inline:char'
      assert.are.same({ '2', 'z' }, add_texts(changed))
    end)

    it('grows spans to whole words on inline:word', function()
      vim.o.diffopt = 'internal,filler,inline:word'
      assert.are.same({ 'foo_baz = 2' }, add_texts(changed))
    end)

    it('merges word spans only across short non-word gaps', function()
      vim.o.diffopt = 'internal,filler,inline:word'
      assert.are.same({ 'B', 'F' }, add_texts({ '-a+b+c+d+e+f+g', '+a+B+c+d+e+F+g' }))
      assert.are.same({ 'xxx', 'yyy' }, add_texts({ '-aaa bbb ccc ddd', '+aaa xxx ccc yyy' }))
    end)

    it('falls back to simple when diffopt sets no inline value', function()
      vim.o.diffopt = 'internal,filler'
      assert.are.same({ 'z = 2' }, add_texts(changed))
    end)
  end)

  describe('compute_intra_hunks grapheme clusters', function()
    local saved

    before_each(function()
      saved = vim.o.diffopt
    end)

    after_each(function()
      vim.o.diffopt = saved
    end)

    --- Spans of a one-line change as `{ col_start, col_end }` pairs per side.
    ---@param old string
    ---@param new string
    ---@param inline string
    ---@return {del: integer[][], add: integer[][]}
    local function spans(old, new, inline)
      vim.o.diffopt = 'internal,filler,inline:' .. inline
      local result = diff.compute_intra_hunks({ '-' .. old, '+' .. new }) or {}
      local out = { del = {}, add = {} }
      for side, list in pairs({ del = result.del_spans or {}, add = result.add_spans or {} }) do
        for _, span in ipairs(list) do
          table.insert(out[side], { span.col_start, span.col_end })
        end
        table.sort(out[side], function(a, b)
          return a[1] < b[1]
        end)
      end
      return out
    end

    --- 1-based byte columns at which Neovim starts a character of the line,
    --- plus `#line + 1`.
    ---@param line string
    ---@return table<integer, boolean>
    local function char_starts(line)
      local starts = { [#line + 1] = true }
      local k = 0
      while true do
        local byte = vim.fn.byteidx(line, k)
        if byte < 0 or byte >= #line then
          return starts
        end
        starts[byte + 1] = true
        k = k + 1
      end
    end

    it('keeps CJK brackets whole', function()
      local both = { { 1, 4 }, { 13, 16 } }
      for _, inline in ipairs({ 'char', 'word' }) do
        assert.are.same({ del = both, add = both }, spans('『あなた』', '「あなた」', inline))
      end
      assert.are.same(
        { del = { { 1, 16 } }, add = { { 1, 16 } } },
        spans('『あなた』', '「あなた」', 'simple')
      )
    end)

    it('spans whole CJK words of different lengths', function()
      for _, inline in ipairs({ 'char', 'word', 'simple' }) do
        assert.are.same(
          { del = { { 1, 7 } }, add = { { 1, 10 } } },
          spans('本屋', '図書館', inline)
        )
        assert.are.same(
          { del = { { 10, 16 } }, add = { { 10, 19 } } },
          spans('これは本屋です', 'これは図書館です', inline)
        )
      end
    end)

    it('starts and ends every span on a character boundary', function()
      local pairs_list = {
        { '『あなた』', '「あなた」' },
        { 'これは本屋です', 'これは図書館です' },
        { 'x\u{263A}\u{FE0E}\u{FE0F}y 👨‍👩‍👧 z', 'x\u{263A}y 👨‍👩 z' },
        { 'cafe\u{301} cre\u{300}me', 'cafe creme' },
        { 'か\u{3099}き\u{3099}く\u{3099}', 'かきく' },
        { '🇯🇵🇺🇸', '🇺🇸🇯🇵' },
        { 'a1\u{FE0F}\u{20E3}b', 'a2\u{FE0F}\u{20E3}b' },
        { 'क्षत्रिय', 'क्षत्र' },
        { '\u{1100}\u{1161}\u{11A8} 한', '각 한' },
        { 'tab\t\u{301}x', 'tab\tx' },
        { 'x\u{644}\u{627}y', 'x\u{644}y' },
        { '日本語 text 混在', '日本語 test 混合' },
        { 'ok ✅ done', 'ok ❌ done' },
        { 'xa\u{301}', 'ya\u{301}' },
        { 'x1\u{FE0F}\u{20E3}', 'y1\u{FE0F}\u{20E3}' },
      }
      for _, pr in ipairs(pairs_list) do
        local starts = { del = char_starts(pr[1]), add = char_starts(pr[2]) }
        for _, inline in ipairs({ 'char', 'simple', 'word' }) do
          local got = spans(pr[1], pr[2], inline)
          assert.is_true(#got.del + #got.add > 0, pr[1])
          for side, list in pairs(got) do
            for _, span in ipairs(list) do
              local where = ('%s %s %q [%d,%d)'):format(inline, side, pr[1], span[1], span[2])
              assert.is_true(starts[side][span[1]] == true, where)
              assert.is_true(starts[side][span[2]] == true, where)
            end
          end
        end
      end
    end)

    it('compares across NUL bytes without truncating', function()
      assert.are.same({ del = { { 4, 7 } }, add = { { 4, 7 } } }, spans('a\0b本', 'a\0b図', 'char'))
      assert.are.same({ del = { { 2, 5 } }, add = { { 2, 5 } } }, spans('\0本', '\0書', 'char'))
    end)

    it('treats each invalid byte as one character', function()
      assert.are.same({ del = { { 2, 3 } }, add = { { 2, 3 } } }, spans('a\255b', 'a\254b', 'char'))
      assert.are.same({ del = { { 2, 5 } }, add = { { 2, 5 } } }, spans('\255本', '\255書', 'char'))
    end)

    it('counts the inline:word merge gap in bytes', function()
      assert.are.same(
        { del = { { 1, 10 } }, add = { { 1, 10 } } },
        spans('aaaうaaa', 'BBBうBBB', 'word')
      )
      local two = { { 1, 4 }, { 10, 13 } }
      assert.are.same({ del = two, add = two }, spans('aaaううaaa', 'BBBううBBB', 'word'))
    end)

    it('keeps a grapheme cluster of several codepoints whole', function()
      assert.are.same(
        { del = { { 2, 11 } }, add = { { 2, 5 } } },
        spans('x\u{263A}\u{FE0E}\u{FE0F}y', 'x\u{263A}y', 'char')
      )
      assert.are.same(
        { del = { { 2, 8 } }, add = { { 2, 5 } } },
        spans('x\u{304B}\u{3099}y', 'x\u{304B}y', 'char')
      )
    end)

    it('covers the whole character where a word ends in a combining mark', function()
      local both = { { 1, 5 } }
      assert.are.same({ del = both, add = both }, spans('xa\u{301}', 'ya\u{301}', 'word'))
      both = { { 1, 9 } }
      assert.are.same(
        { del = both, add = both },
        spans('x1\u{FE0F}\u{20E3}', 'y1\u{FE0F}\u{20E3}', 'word')
      )
    end)

    it('reads a cluster longer than the byteidx() window whole', function()
      -- 40 marks: the first 64-byte window cuts the 31st mark, so the window
      -- must widen once. 70 marks: it must widen twice.
      for _, marks in ipairs({ 40, 70 }) do
        local old = 'x\u{3042}' .. ('\u{301}'):rep(marks) .. 'y'
        local new = 'x\u{3042}' .. ('\u{301}'):rep(marks - 1) .. '\u{300}y'
        local whole = { { 2, 2 * marks + 5 } }
        assert.are.same({ del = whole, add = whole }, spans(old, new, 'char'))
      end
    end)

    it('widens the byteidx() window at its edges', function()
      -- A 4-byte mark cut by the end of the first 64-byte window.
      local old = 'x\u{3042}' .. ('\u{301}'):rep(29) .. '\u{E0100}y'
      local new = 'x\u{3044}' .. ('\u{301}'):rep(29) .. '\u{E0100}y'
      assert.are.same({ del = { { 2, 67 } }, add = { { 2, 67 } } }, spans(old, new, 'char'))
      -- A line one byte longer than the first window.
      old = '\u{3042}' .. ('\u{301}'):rep(31)
      new = '\u{3042}' .. ('\u{301}'):rep(30) .. '\u{300}'
      assert.are.same({ del = { { 1, 66 } }, add = { { 1, 66 } } }, spans(old, new, 'char'))
    end)

    it('splits a truncated sequence at the end of a line into bytes', function()
      assert.are.same(
        { del = { { 9, 10 } }, add = { { 9, 10 } } },
        spans('x\u{304B}\u{3099}\227\129', 'x\u{304B}\u{3099}\227\130', 'char')
      )
    end)

    it('keeps the span past the end of an empty side', function()
      -- An add span on an empty line reaches past its end on purpose: the
      -- per-byte differ produced it, and ASCII results stay bit-identical.
      for _, inline in ipairs({ 'char', 'word', 'simple' }) do
        assert.are.same({ del = { { 1, 4 } }, add = { { 1, 2 } } }, spans('abc', '', inline))
        assert.are.same({ del = { { 1, 2 } }, add = { { 1, 4 } } }, spans('', 'abc', inline))
      end
    end)

    it('spans a precomposed Latin letter whole', function()
      assert.are.same(
        { del = { { 4, 6 } }, add = { { 4, 5 } } },
        spans('caf\u{E9} bar', 'cafe bar', 'char')
      )
      assert.are.same(
        { del = { { 4, 6 } }, add = { { 4, 6 } } },
        spans('caf\u{E9} bar', 'caf\u{E8} bar', 'char')
      )
    end)
  end)
end)
