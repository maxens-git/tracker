-- Exécuté une seule fois, à la création du volume MySQL de dev.
-- La base « tracker » et l'utilisateur « tracker » sont créés par l'image (MYSQL_DATABASE / MYSQL_USER).
CREATE DATABASE IF NOT EXISTS tracker_test CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
GRANT ALL PRIVILEGES ON tracker_test.* TO 'tracker'@'%';
FLUSH PRIVILEGES;
