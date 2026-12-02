require "test_helper"

class HoldingTermsHelperTest < ActionView::TestCase
  test "rate label leaves out a zero spread on an index" do
    term = HoldingTerm.new(rate_index: "CDI", rate_index_percent: 104, fixed_annual_rate: 0)

    assert_no_match(/\+/, holding_rate_label(term))
  end

  test "rate label keeps a real spread and a prefixed rate" do
    assert_match(/\+/, holding_rate_label(HoldingTerm.new(rate_index: "IPCA", fixed_annual_rate: 5.5)))
    assert_not_nil holding_rate_label(HoldingTerm.new(rate_index: "PRE", fixed_annual_rate: 8.92))
  end
end
