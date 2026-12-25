enum SeerRoute: Hashable {
    case review
    case stack(StackKey)
    case settings
    case activity
    case inbox
    case capture(String)
    case change(String)
}
