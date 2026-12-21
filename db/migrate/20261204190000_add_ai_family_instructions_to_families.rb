# What the family tells every AI feature about itself (who is who, which
# payments mean what), appended to the stock prompts instead of replacing them,
# so upstream's prompt improvements still arrive.
class AddAiFamilyInstructionsToFamilies < ActiveRecord::Migration[8.1]
  def change
    add_column :families, :ai_family_instructions, :text
  end
end
