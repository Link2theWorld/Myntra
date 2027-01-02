//! When a change is told, and how often. One switch to another network arrives as many
//! small changes, of which the interface hears the first and then the result.

use std::collections::BTreeSet;
use std::time::Duration;

use tokio::time::Instant;

use super::scene::{Photo, WayOut};
use crate::api::network::{NetworkCause, NetworkMoment, NetworkPhase};

pub const QUIET: Duration = Duration::from_millis(300);
pub const LONGEST: Duration = Duration::from_secs(1);

#[derive(Debug, Default)]
pub struct Reporter {
    known: Option<Photo>,
    sequence: u32,
    burst: Option<Burst>,
}

#[derive(Debug)]
struct Burst {
    began: Instant,
    last: Instant,
    causes: BTreeSet<NetworkCause>,
}

impl Reporter {
    /// The first photo is how things are. `also` holds what no photo shows.
    pub fn see(
        &mut self,
        mut photo: Photo,
        also: impl IntoIterator<Item = NetworkCause>,
        now: Instant,
    ) -> Option<NetworkMoment> {
        let Some(known) = &mut self.known else {
            self.known = Some(photo);
            return self.tell(NetworkPhase::Baseline, BTreeSet::new());
        };
        photo.servers = photo.servers.or_else(|| known.servers.take());
        let mut causes = causes(known, &photo);
        causes.extend(also);
        let is_back = !known.is_online() && photo.is_online();
        *known = photo;
        if causes.is_empty() {
            return None;
        }
        let is_first = self.burst.is_none();
        let burst = self.burst.get_or_insert_with(|| Burst {
            began: now,
            last: now,
            causes: BTreeSet::new(),
        });
        burst.last = now;
        burst.causes.extend(causes);
        let causes = burst.causes.clone();
        (is_first || is_back)
            .then(|| self.tell(NetworkPhase::Changed, causes))
            .flatten()
    }

    /// For a photo that differs because we look at it in another way. That is only news
    /// when the interface shows something else now.
    pub fn adopt(&mut self, photo: Photo, now: Instant) -> Option<NetworkMoment> {
        let shown = |photo: &Photo| (photo.is_online(), photo.vpns.is_empty());
        let known = self.known.as_mut()?;
        if shown(known) != shown(&photo) {
            return self.see(photo, [], now);
        }
        let servers = photo.servers.clone().or_else(|| known.servers.take());
        *known = Photo { servers, ..photo };
        None
    }

    pub fn due(&self) -> Option<Instant> {
        let burst = self.burst.as_ref()?;
        Some((burst.last + QUIET).min(burst.began + LONGEST))
    }

    pub fn settle(&mut self, now: Instant) -> Option<NetworkMoment> {
        if self.due()? > now {
            return None;
        }
        let burst = self.burst.take()?;
        self.tell(NetworkPhase::Settled, burst.causes)
    }

    fn tell(
        &mut self,
        phase: NetworkPhase,
        causes: BTreeSet<NetworkCause>,
    ) -> Option<NetworkMoment> {
        let known = self.known.as_ref()?;
        if phase != NetworkPhase::Baseline {
            self.sequence = self.sequence.wrapping_add(1);
        }
        Some(NetworkMoment {
            sequence: self.sequence,
            phase,
            causes: causes.into_iter().collect(),
            online: known.is_online(),
            other_vpn: !known.vpns.is_empty(),
        })
    }
}

fn causes(before: &Photo, after: &Photo) -> BTreeSet<NetworkCause> {
    let mut causes = BTreeSet::new();
    for (before, after) in [(&before.ipv4, &after.ipv4), (&before.ipv6, &after.ipv6)] {
        match (before, after) {
            (None, None) => {}
            (Some(before), Some(after)) if is_same_card(before, after) => {
                if before.gateway != after.gateway {
                    causes.insert(NetworkCause::Route);
                }
                if before.addresses != after.addresses {
                    causes.insert(NetworkCause::Address);
                }
                if before.link_changes != after.link_changes {
                    causes.insert(NetworkCause::Link);
                }
            }
            _ => {
                causes.insert(NetworkCause::Route);
            }
        }
    }
    if before.is_online() != after.is_online() {
        causes.insert(NetworkCause::Link);
    }
    if let (Some(before), Some(after)) = (&before.servers, &after.servers)
        && before != after
    {
        causes.insert(NetworkCause::Dns);
    }
    if before.vpns != after.vpns {
        causes.insert(NetworkCause::OtherVpn);
    }
    causes
}

fn is_same_card(one: &WayOut, other: &WayOut) -> bool {
    one.card == other.card && one.id == other.id
}
