/// What each measure means, shown by the info button next to it. Thresholds match
/// `Grade` and `Diagnosis` in WifiCore: change them together.
enum MeasureHelp {
    // Wi-Fi link
    static let signal = "How strongly your Mac hears the access point. It's a negative number, and closer to zero is stronger: -65 dBm or better is good, below -72 dBm is poor."
    static let noiseMargin = "How far the signal stands out from background radio noise. 25 dB or more is comfortable. Below 20 dB, expect slowdowns even if the signal is strong."
    static let network = "The name of the Wi-Fi network your Mac is on. macOS hides it until you allow Location."
    static let accessPoint = "The device your Mac is connected to by radio. In a home with several, it should usually be the nearest one."
    static let band = "The radio frequencies in use. 2.4 GHz reaches farthest but is slow and crowded. 5 GHz and 6 GHz are faster but fade sooner through walls."
    static let channel = "The slice of the band in use. Access points on overlapping channels, yours or a neighbour's, have to take turns. A wider channel is faster but overlaps more of them."
    static let linkSpeed = "The rate your Mac's radio is currently sending at. It falls as signal weakens. Real transfers reach about half of it."

    static let accessPointScan = "How strongly your Mac hears each of your access points from where you are, one row per band. If another one on the same band is at least 10 dB stronger than the one in use, your Mac is holding on to the wrong one. Macs only start looking for a better one at about -75 dBm. Scanning takes a few seconds and can briefly interrupt calls."

    // Tests
    static let score = "Out of 100: 80 or more is good, below 60 is poor. Combines signal, stability to the router, and download speed compared with your best room."
    static let routerDelay = "The typical time for a message to reach your router and come back. It stays inside your home, so a high number points to Wi-Fi, not your internet provider. 25 ms or more is slow."
    static let routerJitter = "How much the router delay varies from one reply to the next. High jitter makes calls and games stutter. 10 ms or more is a problem."
    static let routerLoss = "Test messages to your router that got no reply. This is inside your home, so your internet provider isn't the cause. It should be close to 0%; 2% or more is a problem."
    static let internetLoss = "Test messages to a server on the internet that got no reply. If this is high while loss to the router is near 0%, the problem is beyond your Wi-Fi."
    static let nameLookup = "Before your Mac can open a website, it asks a DNS server, usually your router, to turn the name into an address. This is how long the answer typically takes. If lookups are slow, pages start loading late. If they fail, nothing loads although Wi-Fi works."
    static let download = "How fast data arrives from the internet in this spot. It affects streaming, browsing and updates. It can't exceed your internet plan, so compare it with your best room."
    static let upload = "How fast data leaves for the internet from this spot. It affects video calls, backups and sending files. Many internet plans have much slower upload than download."
    static let test = "Use this if you only tried something out, such as turning Wi-Fi off and on. The measurement is then ignored for all suggestions, scores and comparisons. If it was a recording, all of it is ignored. You can undo this in the room's list of measurements, or where the recording is shown."
    static let markTest = "Tick Test for a measurement you made only to try something out, such as after turning Wi-Fi off and on. It's then ignored for suggestions, scores and comparisons, until you clear the mark."
    static let comparedScore = "Out of 100. Both scores use only the tests that were made before and after, so they can differ from the score on the Rooms page. Less than 8 points apart counts as about the same, because measuring twice in the same spot already differs a little."

    // Recordings
    static let length = "The time from the first reading to the last."
    static let weakestSignal = "The lowest signal in this recording. Below -72 dBm is poor. The chart shows when it happened."
    static let roomByRoom = "One entry per visit, in the order you walked. It shows whether your Mac switched access points and how long after you entered. After 30 seconds the app scans and checks whether another access point was at least 10 dB stronger than the one in use."
    static let slowestDelay = "The slowest 5% of replies from your router took longer than this. If it's far above the typical delay, the connection stalls now and then, which you notice in calls."
    static let signalChart = "Signal strength over time. Higher is stronger. The dashed lines part good, fair and poor, and poor is tinted red. Each kind of line is a different access point."

    // Roaming
    static let roamingRooms = "The newest measurement or walk of each room. A room is marked if another of your access points on the same or a faster band was at least 10 dB stronger than the one your Mac was using. Wrong in counts all your measurements of the room and your last walk, because a single one can look fine just after your Mac rejoined Wi-Fi."
    static let roamingDevices = "Which access point each device is on. While the app is open it checks once a minute, so it only knows about switches since then. A device is marked as stuck after ten checks in a row at -70 dBm or weaker on the same access point. That can also mean that nothing better is in reach."
    static let deviceSignal = "How strongly the access point hears the device. It's often weaker than what the device hears."

    // UniFi
    static let radioChannel = "The slice of the band this radio uses. Access points on overlapping channels have to take turns. On 2.4 GHz, use only 1, 6 or 11."
    static let width = "How much of the band this radio's channel takes up. Wider is faster but overlaps more neighbours. On 2.4 GHz, keep it at 20 MHz."
    static let airtime = "How much of the time this channel is busy, including with neighbours' traffic. At 60% or more, devices start waiting for their turn."
    static let retries = "Transmissions that had to be sent again because of interference or distant devices. Under 10% is healthy, 20% or more is a problem."
    static let power = "How loudly this access point transmits. More power isn't always better: devices hear it from farther away and hold on to it too long, and it doesn't hear them any better."
    static let devices = "How many devices are connected to this radio. They share its airtime, so a few busy ones matter more than many idle ones."
    static let heardAtAccessPoint = "How strongly the access point hears your Mac. It's often weaker than what your Mac hears, because a laptop's radio is quieter."
    static let heardNetworks = "Access points your Mac could hear from this room, strongest first, including neighbours'. Closer to zero is stronger. Strong ones on your channel compete with your Wi-Fi."
}
