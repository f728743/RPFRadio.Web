CREATE TABLE IF NOT EXISTS rpf_series (
 id VARCHAR(32) PRIMARY KEY,
 title VARCHAR(255) NOT NULL,
 logo TEXT NOT NULL,
 cover_title VARCHAR(255) NOT NULL,
 cover_logo TEXT NOT NULL,
 owner VARCHAR(100) NOT NULL,
 repository VARCHAR(100) NOT NULL,
 branch VARCHAR(100) NOT NULL,
 manifest_path TEXT NOT NULL,
 sort_order INT NOT NULL,
 aliases TEXT NOT NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS rpf_games (
 id VARCHAR(32) PRIMARY KEY,
 game VARCHAR(12) NOT NULL,
 library VARCHAR(255) NOT NULL,
 station_index INT NOT NULL,
 name VARCHAR(255) NOT NULL,
 description TEXT NOT NULL,
 genre TEXT NOT NULL,
 host TEXT NOT NULL,
 frequency TEXT NOT NULL,
 logo TEXT NOT NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS rpf_streams (
 stationuuid CHAR(36) PRIMARY KEY,
 name VARCHAR(500) NOT NULL,
 url TEXT NOT NULL,
 url_resolved TEXT NOT NULL,
 tested_url TEXT NOT NULL,
 favicon TEXT NOT NULL,
 country TEXT NOT NULL,
 language TEXT NOT NULL,
 tags TEXT NOT NULL,
 ios_playable TINYINT NOT NULL,
 check_status VARCHAR(32) NOT NULL,
 attempts TEXT NOT NULL,
 checked_at BIGINT NOT NULL,
 INDEX active_streams (ios_playable,checked_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
