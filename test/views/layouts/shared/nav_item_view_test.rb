require "test_helper"

class NavItemViewTest < ActionView::TestCase
  test "active nav item carries aria-current=\"page\"" do
    html = render(partial: "layouts/shared/nav_item", locals: {
      name: "Transactions",
      path: "/transactions",
      icon: "credit-card",
      icon_custom: false,
      active: true
    })

    assert_includes html, "aria-current=\"page\""
  end

  test "inactive nav item omits aria-current" do
    html = render(partial: "layouts/shared/nav_item", locals: {
      name: "Transactions",
      path: "/transactions",
      icon: "credit-card",
      icon_custom: false,
      active: false
    })

    assert_not_includes html, "aria-current"
  end

  # The layout filters desktop-only items out of the bottom bar; the partial
  # itself accepts the flag and draws the same link with or without it.
  test "desktop_only defaults off and leaves the item's markup unchanged" do
    locals = { name: "Reports", path: "/reports", icon: "chart-bar", icon_custom: false, active: false }

    without_flag = render(partial: "layouts/shared/nav_item", locals: locals)

    assert_equal without_flag, render(partial: "layouts/shared/nav_item", locals: locals.merge(desktop_only: false))
    assert_equal without_flag, render(partial: "layouts/shared/nav_item", locals: locals.merge(desktop_only: true))
  end

  test "an entry with something waiting draws a dot that names it" do
    signal = NavAttention::Signal.from(urgent: { overdue_bills: 2 }, pending: { suggested_bills: 1 })
    html = render(partial: "layouts/shared/nav_item", locals: {
      name: "Bills", path: "/bills", icon: "receipt", icon_custom: false, active: false,
      attention_key: :bills, attention: signal
    })

    assert_includes html, "data-nav-attention=\"bills\""
    assert_includes html, "2 overdue bills · 1 detected bill to confirm"
  end

  # The empty wrapper stays so a turbo stream can light the dot later.
  test "an entry with nothing waiting keeps the wrapper and no dot" do
    html = render(partial: "layouts/shared/nav_item", locals: {
      name: "Transactions", path: "/transactions", icon: "credit-card", icon_custom: false, active: false,
      attention_key: :transactions, attention: nil
    })

    assert_includes html, "data-nav-attention=\"transactions\""
    assert_not_includes html, "role=\"img\""
  end
end
