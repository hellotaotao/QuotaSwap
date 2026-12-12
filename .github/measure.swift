import AppKit
let base = NSFont.menuBarFont(ofSize: 0)
let font = NSFont(descriptor: base.fontDescriptor.addingAttributes([.featureSettings: [[NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType, NSFontDescriptor.FeatureKey.selectorIdentifier: kMonospacedNumbersSelector]]]), size: base.pointSize)!
for s in ["5h 18% · Wk 24%", "5h 100% · Wk 100%"] {
    print("current label '\(s)': \((s as NSString).size(withAttributes: [.font: font]).width) pt at \(base.pointSize)pt")
}
