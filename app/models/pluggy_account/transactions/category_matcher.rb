# frozen_string_literal: true

# Finds the family's existing Sure category for a Pluggy transaction's
# category code, as RedbarkAccount::Transactions::CategoryMatcher does for
# Redbark's. It never creates a category, and the import adapter applies the
# match through enrich_attribute, so a category the user set or locked wins.
# The family's own locale is tried first: a default category made in
# Portuguese ("Supermercado") matches as well as one made in English.
class PluggyAccount::Transactions::CategoryMatcher
  include PluggyAccount::Transactions::CategoryTaxonomy
  include Transactions::LocaleAwareCategoryMatching

  def initialize(user_categories = [], locale: nil)
    @user_categories = user_categories
    @locale = locale
  end

  # The Category for Pluggy's `categoryId`, or nil when nothing maps to one
  # the family has.
  def match(category_id)
    match_group(category_group(category_id))
  end

  private
    attr_reader :user_categories, :locale
end
