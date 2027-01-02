use std::collections::BTreeMap;
use std::time::Instant;

use serde::{Deserialize, Serialize};
use serde_json::Value;

use super::layout::Layout;
use crate::base::Failure;

/// What a place holds, in the pieces that are compared and put back one by one.
pub type Settings = BTreeMap<String, Value>;

/// A network service, a connection or a desktop: whatever has proxy settings of its own.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Place {
    /// Stays when the user gives the place another name.
    pub id: String,
    pub name: String,
    pub layout: Layout,
    /// The system keeps the settings, and nobody knows who reads them.
    #[serde(default)]
    pub is_unsure: bool,
    /// Goes along with another place, and is not enough by itself.
    #[serde(default)]
    pub is_copy: bool,
}

/// One place on its way from what it holds to what it is going to hold.
#[derive(Clone, Debug)]
pub struct Change {
    pub place: Place,
    pub now: Settings,
    pub then: Settings,
}

/// All that a system has to be able to do. What to write and when is decided above.
pub trait System {
    /// The one in use first.
    fn places(&mut self) -> Result<Vec<Place>, Failure>;

    /// Nothing when the place is gone for good.
    fn read(&mut self, place: &Place) -> Result<Option<Settings>, Failure>;

    /// Changes only what differs between the two.
    fn write(&mut self, place: &Place, now: &Settings, then: &Settings) -> Result<(), Failure>;

    /// Several places at once, where that is faster. Gives an answer for each of them.
    fn write_all(&mut self, changes: &[Change]) -> Vec<Result<(), Failure>> {
        let write = |change: &Change| self.write(&change.place, &change.now, &change.then);
        changes.iter().map(write).collect()
    }

    /// Tells the programs that are running. Called once after some places were written.
    fn finish(&mut self) -> Result<(), Failure>;

    /// Nobody waits for an answer that comes after this.
    fn hurry(&mut self, _until: Option<Instant>) {}
}
