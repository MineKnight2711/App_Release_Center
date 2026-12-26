use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::sync::Arc;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub enum Product {
    Bullion,
    Ring,
    Ron95,
    E5,
    RonV,
    Diesel,
}
pub const PRODUCTS: [Product; 6] = [
    Product::Bullion,
    Product::Ring,
    Product::Ron95,
    Product::E5,
    Product::RonV,
    Product::Diesel,
];
impl Product {
    pub fn code(self) -> &'static str {
        match self {
            Self::Bullion => "SJL1L10",
            Self::Ring => "SJ9999",
            Self::Ron95 => "RON95_III",
            Self::E5 => "E5_RON92",
            Self::RonV => "RON95_V",
            Self::Diesel => "DO_005S",
        }
    }
    pub fn label(self) -> &'static str {
        match self {
            Self::Bullion => "SJC",
            Self::Ring => "Nhẫn 9999",
            Self::Ron95 => "RON 95-III",
            Self::E5 => "E5 RON 92",
            Self::RonV => "RON 95-V",
            Self::Diesel => "DO 0,05S",
        }
    }
    pub fn is_gold(self) -> bool {
        matches!(self, Self::Bullion | Self::Ring)
    }
    pub fn path(self) -> String {
        format!(
            "/v1/{}?product={}",
            if self.is_gold() { "gold" } else { "fuel" },
            self.code()
        )
    }
}

#[derive(Debug, Clone)]
pub struct Price {
    pub primary: i64,
    pub secondary: Option<i64>,
}
#[derive(Debug, Clone)]
pub struct Report {
    pub latest: Price,
    pub checked_at: i64,
    pub daily: Arc<[(String, Price)]>,
    pub intraday: Arc<[(String, Price)]>,
}

pub fn format_number(value: i64) -> String {
    let digits = value.unsigned_abs().to_string();
    let mut s = if value < 0 {
        "-".to_owned()
    } else {
        String::new()
    };
    for (i, c) in digits.chars().enumerate() {
        if i > 0 && (digits.len() - i).is_multiple_of(3) {
            s.push('.');
        }
        s.push(c);
    }
    s
}

pub fn parse(product: Product, data: &Value) -> Result<Report, String> {
    if data["product"] != product.code() {
        return Err("Mã sản phẩm không khớp".into());
    }
    let (a, b) = if product.is_gold() {
        ("buy", "sell")
    } else {
        ("zone1", "zone2")
    };
    let price = |v: &Value| -> Result<Price, String> {
        let primary = v[a].as_i64().filter(|n| *n > 0).ok_or("Giá không hợp lệ")?;
        let secondary = v[b].as_i64().filter(|n| *n > 0);
        if product.is_gold() && secondary.is_none() {
            return Err("Thiếu giá bán".into());
        }
        Ok(Price { primary, secondary })
    };
    let series = |key: &str| -> Result<Arc<[(String, Price)]>, String> {
        let rows = data[key].as_array().ok_or("Thiếu lịch sử giá")?;
        let mut out = Vec::new();
        for row in rows {
            let label = if key == "daily" {
                row["date"].as_str().ok_or("Thiếu ngày")?.to_string()
            } else {
                let t =
                    (row["checkedAt"].as_i64().ok_or("Thiếu thời gian")? % 86400 + 25200) % 86400;
                format!("{:02}:{:02}", t / 3600, t / 60 % 60)
            };
            out.push((label, price(row)?));
        }
        Ok(out.into())
    };
    Ok(Report {
        latest: price(&data["latest"])?,
        checked_at: data["checkedAt"].as_i64().ok_or("Thiếu thời gian")?,
        daily: series("daily")?,
        intraday: series("intraday")?,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn price_format() {
        assert_eq!(format_number(-132000000), "-132.000.000");
    }
    #[test]
    fn missing_second_zone_is_not_zero() {
        let payload = serde_json::json!({"product":"RON95_III","latest":{"zone1":20100},"daily":[],"intraday":[],"checkedAt":1});
        assert_eq!(
            parse(Product::Ron95, &payload).unwrap().latest.secondary,
            None
        );
        assert!(parse(Product::Ring, &payload).is_err());
    }
}
